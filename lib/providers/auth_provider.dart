import '../config/app_config.dart';
import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart' as firebase_auth;
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis_auth/googleapis_auth.dart' as auth;
import 'package:http/http.dart' as http;
import 'package:extension_google_sign_in_as_googleapis_auth/extension_google_sign_in_as_googleapis_auth.dart';

class AuthProvider extends ChangeNotifier {
  static const _driveFileScope = 'https://www.googleapis.com/auth/drive.file';
  static const _appleProviderId = 'apple.com';

  firebase_auth.FirebaseAuth get _firebaseAuth => firebase_auth.FirebaseAuth.instance;
  final GoogleSignIn _googleSignIn = GoogleSignIn(
    scopes: [_driveFileScope],
  );

  String? _pickerAccessToken;
  DateTime? _pickerAccessTokenExpiry;
  String? _pickerSpreadsheetId;

  GoogleSignInAccount? _currentUser;
  GoogleSignInAccount? get currentUser => _currentUser;
  bool get isGoogleDriveConnected => _currentUser != null;
  bool get hasGoogleCloudIdentity {
    if (!AppConfig.personal) return false;
    final user = _firebaseAuth.currentUser;
    if (user == null || user.isAnonymous) return false;
    return user.providerData.any(
      (provider) => provider.providerId == firebase_auth.GoogleAuthProvider.PROVIDER_ID,
    );
  }
  String? get cloudIdentityEmail => AppConfig.personal ? _firebaseAuth.currentUser?.email : null;
  bool get hasAppleCloudIdentity => !AppConfig.personal ? false :
      _firebaseAuth.currentUser?.providerData.any(
        (provider) => provider.providerId == _appleProviderId,
      ) ?? false;
  bool get hasCloudIdentity => hasGoogleCloudIdentity || hasAppleCloudIdentity;

  Future<void> signInWithApple() async {
    final provider = firebase_auth.AppleAuthProvider()..addScope('email');
    final user = _firebaseAuth.currentUser;
    _setLoading(true);
    try {
      if (user == null) {
        await _firebaseAuth.signInWithProvider(provider);
      } else {
        try {
          // 같은 Firebase UID를 유지해야 기존 혜택을 그대로 사용할 수 있습니다.
          await user.linkWithProvider(provider);
        } on firebase_auth.FirebaseAuthException catch (error) {
          if (!user.isAnonymous || error.code != 'credential-already-in-use') {
            rethrow;
          }
          final credential = error.credential;
          if (credential != null) {
            await _firebaseAuth.signInWithCredential(credential);
          } else {
            await _firebaseAuth.signInWithProvider(provider);
          }
        }
      }
    } finally {
      _setLoading(false);
    }
  }

  bool _isLoading = false;
  bool get isLoading => _isLoading;

  AuthProvider() {
    if (!AppConfig.enableGoogleOAuth) return;
    _googleSignIn.onCurrentUserChanged.listen((account) {
      if (_currentUser?.id != account?.id) {
        _pickerAccessToken = null;
        _pickerAccessTokenExpiry = null;
        _pickerSpreadsheetId = null;
      }
      _currentUser = account;
      notifyListeners();
      if (account != null) {
        unawaited(_syncFirebaseIdentity(account));
      }
    });
    unawaited(_restoreGoogleSession());
  }

  Future<void> signIn() async {
    if (!AppConfig.enableGoogleOAuth) return;
    _setLoading(true);
    try {
      final account = await _googleSignIn.signIn();
      if (account != null) {
        _currentUser = account;
        await _syncFirebaseIdentity(account);
      }
    } catch (error) {
      debugPrint("AuthProvider :: Error signing in: $error");
    } finally {
      _setLoading(false);
    }
  }

  Future<void> disconnectGoogleDrive() async {
    _setLoading(true);
    try {
      _pickerAccessToken = null;
      _pickerAccessTokenExpiry = null;
      _pickerSpreadsheetId = null;
      try {
        await _googleSignIn.disconnect();
      } catch (error) {
        debugPrint("AuthProvider :: Google access revocation deferred: $error");
      }
      try {
        await _googleSignIn.signOut();
      } catch (error) {
        debugPrint("AuthProvider :: Google local sign-out deferred: $error");
      }
    } finally {
      _currentUser = null;
      _setLoading(false);
    }
  }

  Future<void> signOut() => disconnectGoogleDrive();

  Future<void> reauthenticateForCloudDeletion() async {
    final firebaseUser = _firebaseAuth.currentUser;
    if (firebaseUser == null || firebaseUser.isAnonymous) return;
    if (hasAppleCloudIdentity) {
      final result = await firebaseUser.reauthenticateWithProvider(
        firebase_auth.AppleAuthProvider(),
      );
      final code = result.additionalUserInfo?.authorizationCode;
      if (code == null || code.isEmpty) {
        throw StateError('Apple 인증을 다시 완료한 후 삭제를 시도해주세요.');
      }
      await _firebaseAuth.revokeTokenWithAuthorizationCode(code);
      return;
    }

    final googleUser = _currentUser;
    if (googleUser == null) {
      throw StateError('클라우드 계정을 삭제하려면 연결했던 Google 계정을 먼저 다시 연결해주세요.');
    }
    if (firebaseUser.email != null && firebaseUser.email != googleUser.email) {
      throw StateError('초기 사용자 혜택을 보관한 Google 계정으로 다시 연결해주세요.');
    }

    final authentication = await googleUser.authentication;
    final credential = firebase_auth.GoogleAuthProvider.credential(
      accessToken: authentication.accessToken,
      idToken: authentication.idToken,
    );
    await firebaseUser.reauthenticateWithCredential(credential);
  }

  Future<auth.AuthClient?> getAuthenticatedClient({String? spreadsheetId}) async {
    final pickerToken = _pickerAccessToken;
    final pickerTokenExpiry = _pickerAccessTokenExpiry;
    if (pickerToken != null &&
        pickerTokenExpiry != null &&
        (_pickerSpreadsheetId == null || _pickerSpreadsheetId == spreadsheetId) &&
        DateTime.now().toUtc().isBefore(pickerTokenExpiry)) {
      final credentials = auth.AccessCredentials(
        auth.AccessToken('Bearer', pickerToken, pickerTokenExpiry),
        null,
        const [_driveFileScope],
      );
      return auth.authenticatedClient(
        http.Client(),
        credentials,
        closeUnderlyingClient: true,
      );
    }

    if (await _googleSignIn.isSignedIn()) {
      return await _googleSignIn.authenticatedClient();
    }
    return null;
  }

  void usePickerAccessToken(String accessToken, {String? spreadsheetId}) {
    _pickerAccessToken = accessToken;
    _pickerAccessTokenExpiry = DateTime.now().toUtc().add(const Duration(minutes: 50));
    _pickerSpreadsheetId = spreadsheetId;
  }

  Future<String?> getAccessToken() async {
    final user = _currentUser ?? await _googleSignIn.signInSilently();
    final authentication = await user?.authentication;
    return authentication?.accessToken;
  }

  Future<void> _restoreGoogleSession() async {
    try {
      final account = await _googleSignIn.signInSilently();
      if (account == null) return;
      _currentUser = account;
      notifyListeners();
      await _syncFirebaseIdentity(account);
    } on Exception catch (error) {
      debugPrint('AuthProvider :: Google session restore deferred: ${error.runtimeType}');
    }
  }

  Future<void> _syncFirebaseIdentity(GoogleSignInAccount account) async {
    if (!AppConfig.personal) return;
    try {
      // Apple로 연결한 혜택 계정은 Sheets용 Google 연결로 전환하지 않습니다.
      if (hasAppleCloudIdentity) return;
      final authentication = await account.authentication;
      if (hasAppleCloudIdentity) return;
      final credential = firebase_auth.GoogleAuthProvider.credential(
        accessToken: authentication.accessToken,
        idToken: authentication.idToken,
      );
      final currentUser = _firebaseAuth.currentUser;

      if (currentUser == null) {
        await _firebaseAuth.signInWithCredential(credential);
        return;
      }

      if (currentUser.isAnonymous) {
        try {
          await currentUser.linkWithCredential(credential);
        } on firebase_auth.FirebaseAuthException catch (error) {
          if (error.code == 'credential-already-in-use' ||
              error.code == 'account-exists-with-different-credential') {
            await _firebaseAuth.signInWithCredential(credential);
          } else {
            rethrow;
          }
        }
        return;
      }

      final linkedGoogleAccount = currentUser.providerData.any(
        (provider) => provider.providerId == firebase_auth.GoogleAuthProvider.PROVIDER_ID,
      );
      if (!linkedGoogleAccount || currentUser.email != account.email) {
        await _firebaseAuth.signInWithCredential(credential);
      }
    } catch (error) {
      debugPrint('AuthProvider :: Firebase identity sync deferred: $error');
    } finally {
      notifyListeners();
    }
  }

  void _setLoading(bool loading) {
    _isLoading = loading;
    notifyListeners();
  }
}
