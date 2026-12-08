import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

/// Serviço de autenticação com Firebase Auth (e-mail e senha).
///
/// Visitantes podem navegar pelo mapa sem login, mas publicar,
/// editar e excluir registros exige uma conta.
class AuthService extends ChangeNotifier {
  final FirebaseAuth _auth = FirebaseAuth.instance;

  User? _user;
  StreamSubscription<User?>? _subscription;

  User? get user => _user;
  bool get isAuthenticated => _user != null;
  String? get uid => _user?.uid;

  String get displayName {
    final u = _user;
    if (u == null) return '';
    final name = u.displayName;
    if (name != null && name.trim().isNotEmpty) return name.trim();
    final email = u.email ?? '';
    if (email.contains('@')) return email.split('@').first;
    return 'Usuário';
  }

  /// Começa a ouvir as mudanças de login (entrou/saiu).
  void init() {
    _user = _auth.currentUser;
    _subscription = _auth.authStateChanges().listen((user) {
      _user = user;
      notifyListeners();
    });
  }

  Future<void> signIn({required String email, required String password}) async {
    try {
      await _auth.signInWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
    } on FirebaseAuthException catch (e) {
      throw AuthException(_mensagemAmigavel(e));
    } catch (_) {
      throw const AuthException(
        'Não foi possível entrar. Verifique sua conexão e tente de novo.',
      );
    }
  }

  Future<void> signUp({
    required String name,
    required String email,
    required String password,
  }) async {
    try {
      final credential = await _auth.createUserWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
      if (name.trim().isNotEmpty) {
        await credential.user?.updateDisplayName(name.trim());
        await credential.user?.reload();
        _user = _auth.currentUser;
        notifyListeners();
      }
    } on FirebaseAuthException catch (e) {
      throw AuthException(_mensagemAmigavel(e));
    } catch (_) {
      throw const AuthException(
        'Não foi possível criar a conta. Verifique sua conexão e tente de novo.',
      );
    }
  }

  Future<void> signOut() async {
    await _auth.signOut();
  }

  String _mensagemAmigavel(FirebaseAuthException e) {
    switch (e.code) {
      case 'user-not-found':
      case 'wrong-password':
      case 'invalid-credential':
        return 'E-mail ou senha incorretos. Confira e tente de novo.';
      case 'invalid-email':
        return 'Esse e-mail não parece válido.';
      case 'email-already-in-use':
        return 'Já existe uma conta com esse e-mail. Tente entrar.';
      case 'weak-password':
        return 'A senha precisa ter pelo menos 6 caracteres.';
      case 'network-request-failed':
        return 'Sem conexão com a internet. Tente novamente.';
      case 'too-many-requests':
        return 'Muitas tentativas. Aguarde um pouco e tente de novo.';
      case 'operation-not-allowed':
        return 'O login por e-mail ainda não foi ativado no Firebase.';
      default:
        return 'Algo deu errado (${e.code}). Tente de novo.';
    }
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }
}

/// Erro de autenticação com mensagem pronta para mostrar ao usuário.
class AuthException implements Exception {
  final String message;
  const AuthException(this.message);

  @override
  String toString() => message;
}
