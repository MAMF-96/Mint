# Mint

- With every change people can see, check `README.md`, `README.ar.md` and `docs/images` against the app: add, correct and remove so they describe the app as it is now. The steps are in `docs/DEVELOPING.md`.
- The README files are written for people with no technical knowledge, like a Play Store page. They are about Mint only: never name or compare other finance apps.
- To publish, raise the version (`pubspec.yaml`, `lib/services/update_service.dart`, both README files) and push to `main`. The Release workflow does the rest.
