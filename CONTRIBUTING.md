# Contributing to Reelmark

Thanks for helping. Bug reports, ideas and pull requests are all welcome.

## Reporting a bug

[Open an issue](https://github.com/satheez/reelmark/issues/new) and include:

- Mac or Windows, and the system version (for example macOS 26.1, or Windows 11 24H2)
- The Reelmark version (Settings → About)
- What you recorded (full screen, area or window) and what went wrong
- On Windows, anything in `%APPDATA%\Reelmark\errors.log`

## Making a change

1. Fork the repository and create a branch from `main`.
2. Build and try your change:
   - Mac: `cd mac && ./build.sh --run` (see [mac/README.md](mac/README.md))
   - Windows: `cd windows; .\build.ps1 -Run` (see [windows/README.md](windows/README.md))
3. Keep the two apps in step where it makes sense. If you add a feature to one, say in the pull request whether the other needs it too.
4. Open a pull request describing what changed and why. The GitHub build checks that both apps still build.

## Style

- Follow the style of the code around your change.
- Keep the apps small and focused on recording. Features that need an account, a server or an internet connection don't fit.
- Write interface text in plain, short sentences, the way the rest of the app does.

By contributing, you agree that your work is released under the [MIT licence](LICENSE).
