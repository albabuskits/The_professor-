import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import 'app_database.dart';

/// Cross-platform local database connection (Native on mobile/desktop,
/// Wasm/sqlite3 on web) backed by drift_flutter.
QueryExecutor openProfessorConnection({String name = 'professor_local'}) => driftDatabase(name: name);

/// Opens the app database using the platform default storage location.
AppDatabase openAppDatabase({String name = 'professor_local'}) => AppDatabase(openProfessorConnection(name: name));
