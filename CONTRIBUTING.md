# Contributing

**Found a bug?** Open an issue. Say which macOS version and displays you use, what you did, and what happened. Settings › Updates shows the result of the self-test, and `~/Library/Logs/Stow.log` often has the reason. Look through the log before you post it: it lists app names.

**Found a security problem?** Please do not open a public issue. Use *Security › Report a vulnerability* on GitHub.

**Want to change code?**

1. For anything bigger than a fix, open an issue first, so we can agree on it.
2. Read [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).
3. Keep it small. No packages, and nothing that sends data anywhere without asking the user first.
4. Run `./build.sh`. The checks in `tests/main.swift` must pass. If you change logic in `Model.swift`, add a check.
5. Try it with and without a second display if you can, and say in the pull request what you tested.

If you use a private part of macOS, add it to `Sources/Compat.swift` and make sure the app still runs without it.
