# Security Policy

## Reporting a vulnerability

If you discover a security vulnerability in the Tigr compiler, runtime, or
tools, please report it responsibly.

**Do not open a public GitHub issue for security vulnerabilities.**

Instead, please email the maintainers directly or use
[GitHub's private vulnerability reporting](https://github.com/conkiubebong/tigr/security/advisories/new).

We will acknowledge your report within 48 hours and aim to provide a fix or
mitigation within 7 days for critical issues.

## Scope

The following are in scope for security reports:

- Memory safety bugs in compiled Tigr programs
- Compiler bugs that produce incorrect or unsafe native code
- Sandbox escapes in the evaluator/REPL
- Supply chain issues in dependencies
- Vulnerabilities in the package registry or installer

## Supported versions

Security fixes are applied to the `main` branch. Check the release notes for published fixes.
