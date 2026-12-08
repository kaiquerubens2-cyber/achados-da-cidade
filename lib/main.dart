import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:achados_da_cidade/nav.dart';
import 'package:achados_da_cidade/services/auth_service.dart';
import 'package:achados_da_cidade/services/item_service.dart';
import 'package:achados_da_cidade/services/notification_service.dart';
import 'package:achados_da_cidade/theme.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Inicializa o Firebase antes de carregar os serviços.
  await Firebase.initializeApp();

  // Notificações de itens novos: inicializa e agenda a verificação
  // periódica sem bloquear a abertura do app.
  unawaited(NotificationService.initNotifications());
  unawaited(NotificationService.schedulePeriodicCheck());

  final authService = AuthService()..init();

  // O ItemService ouve o Firestore em tempo real; não é preciso
  // esperar o carregamento para abrir o app.
  final itemService = ItemService()..init();

  runApp(MyApp(
    authService: authService,
    itemService: itemService,
  ));
}

class MyApp extends StatelessWidget {
  final AuthService authService;
  final ItemService itemService;

  const MyApp({
    super.key,
    required this.authService,
    required this.itemService,
  });

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: authService),
        ChangeNotifierProvider.value(value: itemService),
      ],
      child: Consumer<AuthService>(
        builder: (context, auth, _) => MaterialApp.router(
          title: 'Achados da Cidade',
          debugShowCheckedModeBanner: false,
          theme: lightTheme,
          darkTheme: darkTheme,
          themeMode: ThemeMode.system,
          routerConfig: AppRouter.createRouter(auth),
        ),
      ),
    );
  }
}
