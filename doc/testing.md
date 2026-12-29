# Verification

Use the Flutter stable channel. Run flutter pub get, dart analyze and flutter test in the root and each optional package. Run dart tool/check_release.dart at the repository root to stage the four archives independently. In-place validation of nested packages can inherit parent exclusions. Local overrides point extensions at the staged core. Repeat with a hosted core before releasing extensions.

| Check | Command |
|---|---|
| Host app | dart tool/native/run.dart macos |
| Android | dart tool/native/run.dart emulator-5554 |
| Linux desktop with a keyring session | dart tool/native/run.dart linux |
| Windows desktop | dart tool/native/run.dart windows |
| iOS simulator build only | dart tool/native/run.dart ios-build |
| Debug frame sample | dart tool/native/run.dart emulator-5554 --frames |
| 500 MiB stream | flutter test --dart-define=MEDIA_MIB=500 test/reliability_test.dart |
| Cross-process locking | dart tool/lock_check.dart |
| Isolated POSIX crash probe | dart tool/crash_check.dart |
| Linux process I/O counters | dart tool/disk_check.dart |
| Timed fixture | flutter test benchmark/profile_test.dart -r expanded |

The crash probe terminates only a child it creates. The disk-full variant needs an isolated Linux container with a 1 MiB tmpfs at /fault. Never run a fill test on a real database volume. The Linux keyring must already be initialized in the session. The macOS fixture explicitly tests the login keychain. Protected keychain access requires a properly signed host with entitlements.

Performance tests run in a debug runner. Results depend on workload, device and flush semantics. Peak process memory includes Flutter. A successful process restart does not prove power-loss safety. See [verification matrix](verification.md).

## Reproducing performance checks

- Run `dart compile exe benchmark/scale.dart -o build/scale`. Run the binary once per size with 10000, 100000 or 1000000 as its argument. Use a fresh process for each peak RSS measurement. This direct engine fixture deliberately postpones compaction until after all 1,000-key batches. It times two generations and validates every value on the first reopen.
- Run `flutter test --no-pub -r expanded benchmark/access_test.dart` for the first indexed range, 50 repeated ranges, ten descending pages and 500 cache writes. Use the same Flutter revision, host and dataset. Record cold and repeated timings separately.
- Run `dart tool/native/run.dart macos-release` to build and run the disposable release host. This probe validates 10,000 values in each mode after reopening. The macOS smoke test checks secure storage separately.
- Run the Windows verification workflow on a Windows runner with Flutter desktop prerequisites. It requires an interactive credential store for the native test. A configured workflow is not a passing run.
