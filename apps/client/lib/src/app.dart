import 'package:flutter/material.dart';

import 'update/update_prompt.dart';

/// Root widget of the client app. The full GoRouter shell arrives with the
/// navigation slice; for now this is a Material 3 scaffold shell.
class ProfessorClientApp extends StatelessWidget {
  const ProfessorClientApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'The Professor — Client',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(useMaterial3: true, colorSchemeSeed: Colors.indigo),
      home: const _Home(),
    );
  }
}

class _Home extends StatelessWidget {
  const _Home();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Stack(
          children: [
            Text('The Professor — Client (shell pending)'),
            UpdatePromptWidget(),
          ],
        ),
      ),
    );
  }
}
