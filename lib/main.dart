import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:provider/provider.dart';

import 'screens/splash_screen.dart';
import 'services/mesh_service.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Hive.initFlutter();

  final service = MeshService();
  await service.init();

  runApp(RescueMeshApp(service: service));
}

class RescueMeshApp extends StatelessWidget {
  const RescueMeshApp({super.key, required this.service});

  final MeshService service;

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider.value(
      value: service,
      child: MaterialApp(
        title: 'RescueMesh AI',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light,
        home: const SplashScreen(),
      ),
    );
  }
}
