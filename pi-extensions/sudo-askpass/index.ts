/**
 * sudo-askpass — permission-gated privileged commands for the pi agent.
 *
 * Replaces pi-archimedes-sudo. Design goals:
 *
 * 1. The agent NEVER sees, receives, or stores a sudo password. It is
 *    entered by the user in a KDE Plasma dialog (kdialog) launched by sudo
 *    itself via SUDO_ASKPASS + `sudo -A` — the password travels directly
 *    from the dialog to sudo and never enters the pi/agent process, argv,
 *    env, context, or logs.
 * 2. Every command that touches sudo is confirmed by the user FIRST,
 *    showing the exact command and the agent-supplied reason. Without
 *    explicit approval nothing runs and no password dialog appears.
 * 3. The command is executed AS-IS through `bash -c` with SUDO_ASKPASS set
 *    in the environment. Quotes, pipes and redirects behave exactly as
 *    they would in a real shell, which makes remote sudo work naturally:
 *    `ssh host 'sudo -n fail2ban-client status sshd'` runs verbatim over
 *    ssh instead of being mangled into sudo's argv. A leading local
 *    `sudo` gets `-A` injected so the GUI askpass is used instead of a
 *    dead tty prompt.
 * 4. A tool_call guard blocks the built-in `bash` tool from running ANY
 *    command containing `sudo` (as a word, anywhere — including inside
 *    quotes on a remote server). All such commands must go through this
 *    tool, so every sudo-flavored path crosses the approval dialog.
 *
 * Password security is enforced by construction: we never read or write a
 * password; we only set SUDO_ASKPASS and let sudo call the helper.
 */

import { spawn } from "node:child_process";
import { existsSync } from "node:fs";
import type { ExtensionAPI, ExtensionContext, ToolDefinition } from "@earendil-works/pi-coding-agent";
import { Type, type Static } from "typebox";

// ── Schema ───────────────────────────────────────────────────────────────

const SudoAskpassParamsSchema = Type.Object({
	command: Type.String({
		description:
			"Full shell command to run, executed as-is via `bash -c` with SUDO_ASKPASS set. Include `sudo` in the command where root or remote privileges are needed: `sudo nixos-rebuild switch` (local root) or `ssh host 'sudo -n cmd'` (remote). Quotes, pipes and redirects work normally.",
	}),
	reason: Type.String({
		description:
			"Human-readable explanation of why this privileged command is needed. Shown to the user for approval, so it should be specific and honest.",
	}),
});

type SudoAskpassInput = Static<typeof SudoAskpassParamsSchema>;

// ── Askpass helper resolution ────────────────────────────────────────────

// Give every local `sudo` the -A flag, wherever it sits in the command.
//
// SUDO_ASKPASS on its own is inert — sudo consults the askpass helper only
// when -A is present (or `askpass` is set in sudoers). Injecting it only for a
// leading `sudo` silently broke `cd … && sudo …`: sudo fell through to a
// /dev/tty prompt with stdio piped, so no dialog appeared and the user's
// typing went to pi's prompt instead.
//
// A `sudo` counts as being in command position when it follows the start of
// the string, a shell operator, or a shell keyword — AND it is not inside
// quotes. Skipping quoted regions is what keeps remote `ssh host "cd /x &&
// sudo reboot"` intact: that sudo runs on the other machine, under that
// host's sudoers, and -A would only break it.
//
// shortcut: this is a regex over shell text, not a parser. It can be fooled by
// a sudo hidden in $var or an unusual quoting construct. Good enough for an
// agent-facing guard whose failure mode is a visible sudo error, not a leak;
// replace with a real shell parser if it ever silently misfires.
const COMMAND_POSITION = String.raw`(^|[;&|(]\s*|\b(?:then|do|else)\s+)`;

// Split a shell string into quoted / unquoted chunks, keeping the quotes in the
// output so the joined result is byte-identical to the input.
function splitOnQuotes(command: string): { text: string; quoted: boolean }[] {
	const out: { text: string; quoted: boolean }[] = [];
	let buf = "";
	let quoted = false;
	let quote: string | null = null;
	for (let i = 0; i < command.length; i++) {
		const ch = command[i];
		if (quote) {
			buf += ch;
			if (ch === "\\" && quote === '"' && i + 1 < command.length) buf += command[++i];
			else if (ch === quote) {
				quote = null;
				out.push({ text: buf, quoted: true });
				buf = "";
				quoted = false;
			}
			continue;
		}
		if (ch === "'" || ch === '"') {
			if (buf) out.push({ text: buf, quoted: false });
			buf = ch;
			quote = ch;
			quoted = true;
			continue;
		}
		buf += ch;
	}
	if (buf) out.push({ text: buf, quoted });
	return out;
}

function addAskpassFlag(command: string): string {
	// -A already present right after sudo: leave that occurrence alone.
	const re = new RegExp(`${COMMAND_POSITION}sudo(?!\\s+-A)(?=\\s|$)`, "g");
	// Rewrite only unquoted chunks; quoted text is forwarded verbatim.
	return splitOnQuotes(command)
		.map((chunk) =>
			chunk.quoted ? chunk.text : chunk.text.replace(re, (_m, prefix: string) => `${prefix}sudo -A`),
		)
		.join("");
}

function resolveAskpass(): string | null {
	if (process.env.SUDO_ASKPASS) return process.env.SUDO_ASKPASS;
	const fallback = `${process.env.HOME ?? ""}/.config/askpass`;
	return fallback;
}

// ── The tool ─────────────────────────────────────────────────────────────

function createSudoAskpassTool(): ToolDefinition<typeof SudoAskpassParamsSchema> {
	return {
		name: "sudo_askpass",
		label: "Sudo (askpass)",
		description:
			"Run a privileged command after the user approves it — local root commands (`sudo …`) and remote ones (`ssh host 'sudo …'`). The command is executed as-is via `bash -c` with SUDO_ASKPASS set, so quotes/pipes work and any sudo password prompt is answered in a GUI dialog the agent never sees. The bash tool refuses any command containing sudo; route all of them here.",
		promptSnippet: "Run a sudo/root or remote-privileged command with explicit user approval.",
		promptGuidelines: [
			"Any command that contains `sudo` — local or inside quotes on a remote server — must go through sudo_askpass; the bash tool blocks it.",
			"The sudo_askpass tool shows the user the exact command and your stated reason and requires their approval before anything runs.",
			"Passwords are never passed through the agent; the user enters them in a GUI dialog via SUDO_ASKPASS.",
		],

		parameters: SudoAskpassParamsSchema,

		async execute(_toolCallId, params: SudoAskpassInput, signal, ..._rest): Promise<{ content: { type: "text"; text: string }[]; details: Record<string, unknown> }> {
			// ctx is the 5th arg; pull it from the tuple
			const ctx = _rest[_rest.length - 1] as ExtensionContext;
			const { command, reason } = params;
			const trimmed = command.trim();
			if (trimmed.length === 0) {
				return { content: [{ type: "text", text: "Empty command." }], details: { command, approved: false } };
			}
			// Inject -A into EVERY local sudo in the command, not just a leading
			// one. SUDO_ASKPASS alone does nothing: sudo only calls the askpass
			// helper when -A is on the command line (or askpass is forced in
			// sudoers). So a command shaped `cd /x && sudo nixos-rebuild switch`
			// used to reach sudo WITH SUDO_ASKPASS set but WITHOUT -A — sudo then
			// opened /dev/tty and waited for a password nobody could type, because
			// stdio is piped. The user saw no dialog, and their keystrokes landed
			// in pi's own prompt (reported as pi "capturing my mouse movement as
			// control characters"). That was this regex requiring ^sudo.
			//
			// Now every `sudo` that is a command position gets -A: start of the
			// line, after `&&`/`||`/`;`/`|`/`&`/`(`, or after `then`/`do`/`else`.
			// Remote sudo inside ssh quotes is left alone — those hosts use
			// NOPASSWD and -A there would only break them.
			const exec = addAskpassFlag(trimmed);

			// 1. Require interactive UI for approval.
			if (!ctx.hasUI || ctx.mode !== "tui") {
				return {
					content: [
						{
							type: "text",
							text: "sudo_askpass requires an interactive session (TUI) for approval and the GUI password dialog. Refusing in headless/RPC mode.",
						},
					],
					details: { command, reason, approved: false },
				};
			}

			// 2. Ask for explicit approval showing command + reason, BEFORE any dialog.
			const message = [
				"This will run with elevated privileges:",
				"",
				`  $ ${exec}`,
				"",
				`  Reason: ${reason}`,
				"",
				"The sudo password will be requested in a GUI dialog after you approve.",
			].join("\n");
			const approved = await ctx.ui.confirm("Confirm privileged command", message);
			if (!approved) {
				return {
					content: [{ type: "text", text: "Command not approved — nothing was run, no password dialog was shown." }],
					details: { command, reason, approved: false },
				};
			}

			// 3. Resolve askpass (kdialog) helper.
			const askpass = resolveAskpass();
			if (!askpass) {
				return { content: [{ type: "text", text: "No SUDO_ASKPASS helper configured; cannot prompt for a password." }], details: { command, approved: true } };
			}
			if (!existsSync(askpass)) {
				return { content: [{ type: "text", text: `Askpass helper not found at ${askpass}. Is kdialog installed?` }], details: { command, approved: true } };
			}

			// 4. Run the command as-is through bash -c with SUDO_ASKPASS set.
			//    sudo (local) invokes askpass (kdialog) for the password itself;
			//    remote sudo rides through ssh verbatim. We never see passwords.
			const result = await runShellAsIs(exec, askpass, signal);
			return {
				content: [
					{
						type: "text",
						text:
							`exit code: ${result.exitCode ?? "null"}\n` +
							(result.stdout ? `stdout:\n${result.stdout}` : "") +
							(result.stderr ? `stderr:\n${result.stderr}` : "") +
							(result.error ? `error: ${result.error}` : ""),
					},
				],
				details: { command, reason, approved: true, exitCode: result.exitCode },
			};
		},
	};
}

interface SudoResult {
	exitCode: number | null;
	stdout: string;
	stderr: string;
	error?: string;
}

function runShellAsIs(command: string, askpass: string, signal?: AbortSignal): Promise<SudoResult> {
	return new Promise((resolve) => {
		let stdout = "";
		let stderr = "";
		const child = spawn("bash", ["-c", command], {
			env: { ...process.env, SUDO_ASKPASS: askpass },
			stdio: ["ignore", "pipe", "pipe"],
		});
		child.stdout?.on("data", (d: Buffer) => (stdout += d.toString()));
		child.stderr?.on("data", (d: Buffer) => (stderr += d.toString()));
		child.on("error", (err: Error) => resolve({ exitCode: -1, stdout, stderr, error: err.message }));
		child.on("close", (code: number | null) => resolve({ exitCode: code, stdout, stderr }));
		if (signal) {
			if (signal.aborted) child.kill("SIGKILL");
			else signal.addEventListener("abort", () => child.kill("SIGKILL"), { once: true });
		}
	});
}

// ── Bash guard: block raw sudo in the built-in bash tool ────────────────
// Strict by design: ANY occurrence of the word sudo — first word, after a
// pipe, or inside quotes destined for a remote server — must cross the
// approval dialog above. False positives ("man sudo", grep on the word)
// are cheap; a missed sudo path is not.

function looksLikeSudo(command: string): boolean {
	return /\bsudo\b/i.test(command);
}

// ── Registration ──────────────────────────────────────────────────────────

export default function (pi: ExtensionAPI): void {
	pi.registerTool(createSudoAskpassTool());

	// Block direct sudo in the bash tool so the agent can't reach stdin-typing
	// or otherwise handle the password. Everything elevated goes through the
	// sudo_askpass tool above.
	pi.on("tool_call", (event) => {
		if (event.toolName !== "bash") return undefined;
		const input = event.input as { command?: unknown } | undefined;
		const command = typeof input?.command === "string" ? input.command : "";
		if (looksLikeSudo(command)) {
			return {
				block: true,
				reason:
					"Commands containing `sudo` are blocked in the bash tool — including inside quotes for a remote server. Use the sudo_askpass tool with the command as-is; it asks for approval and runs it verbatim with SUDO_ASKPASS set.",
			};
		}
		return undefined;
	});
}
