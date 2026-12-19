# Contributing to NotchClip

Thanks for helping.

- **Found a bug?** Open an issue with your macOS version, Mac model and the steps to reproduce it. Remove anything private from screenshots first.
- **Have an idea?** Open an issue before writing a large change, so we can agree on it.
- **Sending a pull request?** Keep it to one change, and run these first:

```bash
scripts/test.sh
scripts/build-app.sh
build/NotchClip.app/Contents/MacOS/NotchClip --self-test
```

Three rules keep the app what it is:

1. No network code and no network permission.
2. Apple frameworks only, no third-party packages.
3. It must build with the Command Line Tools, so no `@State` or SwiftData macros.

By contributing, you agree that your work is released under the [MIT License](LICENSE).
