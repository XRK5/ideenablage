# Contributing

Thanks for helping! Issues and pull requests are welcome in English or German.

## Report a bug or suggest an idea

Use the [issue forms](https://github.com/XRK5/ideenablage/issues/new/choose).
Please include the app version (number of the release you installed), your device (Linux, Windows or Android) and the steps to reproduce.
Do not post passwords, recovery codes, Dropbox keys or private notes.

## Pull requests

1. Fork the repository and create a branch from `main`.
2. Keep changes small and focused, one topic per pull request.
3. Run `flutter analyze` and `flutter test` before you push. Add tests for new logic.
4. Put every user-facing text through `tr()` and add the English text to `assets/i18n/en.json`. Keep texts short.
5. Do not change the data format (files in `Documents/Ideenablage`) without discussing it in an issue first.
6. Do not change `version` in `pubspec.yaml`: a push to `main` with a new version publishes a release.

By contributing you agree that your work is licensed under the [GPL-3.0](LICENSE).
Please follow the [Code of Conduct](CODE_OF_CONDUCT.md).
