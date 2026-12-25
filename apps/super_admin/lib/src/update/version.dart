/// Repository used to discover published releases (owner/repo).
const String kRepo = 'albabuskits/The_professor-';

/// The version of this build. CI passes `--dart-define=APP_VERSION=v1.2.3`
/// (the `v` is stripped by the checker).
const String appVersion = String.fromEnvironment('APP_VERSION', defaultValue: '0.1.0');
