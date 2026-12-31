import 'package:build_tool/src/builder.dart';
import 'package:build_tool/src/cargo.dart';
import 'package:build_tool/src/options.dart';
import 'package:build_tool/src/target.dart';
import 'package:build_tool/src/util.dart';
import 'package:test/test.dart';

void main() {
  test('parseBuildConfiguration', () {
    var b = BuildEnvironment.parseBuildConfiguration('debug');
    expect(b, BuildConfiguration.debug);

    b = BuildEnvironment.parseBuildConfiguration('profile');
    expect(b, BuildConfiguration.profile);

    b = BuildEnvironment.parseBuildConfiguration('release');
    expect(b, BuildConfiguration.release);

    b = BuildEnvironment.parseBuildConfiguration('debug-dev');
    expect(b, BuildConfiguration.debug);

    b = BuildEnvironment.parseBuildConfiguration('profile');
    expect(b, BuildConfiguration.profile);

    b = BuildEnvironment.parseBuildConfiguration('profile-prod');
    expect(b, BuildConfiguration.profile);

    // fallback to release
    b = BuildEnvironment.parseBuildConfiguration('unknown');
    expect(b, BuildConfiguration.release);
  });

  test('the rustflags of the crate reach cargo', () async {
    addTearDown(() => testRunCommandOverride = null);
    Map<String, String>? environment;
    testRunCommandOverride = (args) {
      environment = args.environment;
      return TestRunCommandResult();
    };

    Future<void> build(List<String> rustflags) => RustBuilder(
          target: Target.forRustTriple('aarch64-apple-ios')!,
          environment: BuildEnvironment(
            configuration: BuildConfiguration.release,
            crateOptions: CargokitCrateOptions(cargo: {
              BuildConfiguration.release: CargoBuildOptions(
                toolchain: Toolchain.stable,
                flags: [],
                rustflags: rustflags,
              ),
            }),
            targetTempDir: 'target',
            manifestDir: 'crate',
            crateInfo: CrateInfo(packageName: 'crate'),
            isAndroid: false,
          ),
        ).build();

    await build(['--cfg', 'aes_armv8']);
    expect(environment, {'CARGO_ENCODED_RUSTFLAGS': '--cfg\x1faes_armv8'});
    await build([]);
    expect(environment, isEmpty);
  });
}
