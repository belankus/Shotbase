# Security policy

Only the latest public preview is supported. Preview builds are unsigned. Verify the SHA-256 against the release manifest before running them.

Use **Security → Report a vulnerability** on the official repository when private vulnerability reporting is enabled. If unavailable, request a private reporting channel from the maintainer without disclosing details in public. Do not publish exploit details, private screenshots, focus data, usernames or database files.

Include the affected version, Windows build, impact and minimal reproduction using synthetic files. Maintainers should reproduce in an isolated profile, acknowledge privately and coordinate disclosure after a fix. Enable private vulnerability reporting before the first public release.

The UI and agent share a Windows account. Local processes running as that user are inside the trust boundary. The library, backups and preview cache are local files, not an encrypted vault. Excluding a folder does not erase old backups. Quit the tray agent before backing up or moving the library.
