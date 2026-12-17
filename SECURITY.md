# Security policy

## Scope

This app runs unsandboxed with Accessibility permission and can synthesize input, run shell commands
and AppleScript, and seize a HID device. Treat a `config.jsonc` from someone else as you would treat
a shell script from someone else: `shell` and `applescript` bindings run whatever they say.

The dictation and focus features inspect accessible text fields and watch for paste events. A successful remote dictation round can send Return automatically.

## Reporting a vulnerability

Please do **not** open a public issue for anything exploitable. Use GitHub's private reporting —
**Security → Report a vulnerability** on this repository — and include what an attacker would need
(local access, a crafted config, a paired device) and what they gain.
