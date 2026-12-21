import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';

import '../config/app_config.dart';

Future<void> startLmsApp() async {
  const emulatorHost = String.fromEnvironment('LMS_EMULATOR_HOST');
  const project = String.fromEnvironment('LMS_FIREBASE_PROJECT');
  const apiKey = String.fromEnvironment('LMS_FIREBASE_API_KEY');
  const senderId = String.fromEnvironment('LMS_FIREBASE_SENDER_ID');
  const appId = String.fromEnvironment('LMS_FIREBASE_APP_ID');
  final local = emulatorHost.isNotEmpty;
  if (!local &&
      [project, apiKey, senderId, appId].any((value) => value.isEmpty)) {
    runApp(
      const MaterialApp(
        home: Scaffold(body: Center(child: Text('LMS Firebase 설정이 필요합니다.'))),
      ),
    );
    return;
  }
  final projectId = local ? 'demo-memorize-lms' : project;
  final app = await Firebase.initializeApp(
    options: FirebaseOptions(
      apiKey: local ? 'demo-api-key' : apiKey,
      appId: local ? '1:1234567890:web:abcdef123456' : appId,
      messagingSenderId: local ? '1234567890' : senderId,
      projectId: projectId,
      authDomain: local ? null : '$projectId.firebaseapp.com',
    ),
  );
  final auth = FirebaseAuth.instanceFor(app: app);
  if (local) {
    await auth.useAuthEmulator(emulatorHost, 9199);
  }
  if (kIsWeb) await auth.setPersistence(Persistence.SESSION);
  final endpoint =
      local
          ? Uri.http('$emulatorHost:5101', '/$projectId/asia-northeast3/')
          : Uri.https('asia-northeast3-$projectId.cloudfunctions.net', '/');
  runApp(
    MaterialApp(
      title: AppConfig.appName,
      theme: ThemeData(colorSchemeSeed: AppConfig.primaryColor),
      home: _LmsAccessScreen(auth: auth, endpoint: endpoint, local: local),
    ),
  );
}

class _LmsAccessScreen extends StatefulWidget {
  const _LmsAccessScreen({
    required this.auth,
    required this.endpoint,
    required this.local,
  });
  final FirebaseAuth auth;
  final Uri endpoint;
  final bool local;

  @override
  State<_LmsAccessScreen> createState() => _LmsAccessScreenState();
}

class _LmsAccessScreenState extends State<_LmsAccessScreen> {
  final _academy = TextEditingController(text: AppConfig.academyCode);
  final _student = TextEditingController();
  final _pin = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _invoiceId = TextEditingController();
  final _received = TextEditingController();
  bool _busy = false;
  String? _message;
  FirebaseAuth get _auth => widget.auth;
  bool get _teacher => AppConfig.role == AppRole.teacherOnly;
  bool get _billingOperator =>
      _teacher && const bool.fromEnvironment('LMS_BILLING_OPERATOR');

  @override
  void dispose() {
    for (final controller in [
      _academy,
      _student,
      _pin,
      _email,
      _password,
      _invoiceId,
      _received,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<Map<String, dynamic>> _call(
    String name,
    Map<String, dynamic> data, {
    bool authenticated = true,
  }) async {
    final token = authenticated ? await _auth.currentUser?.getIdToken() : null;
    final response = await http
        .post(
          widget.endpoint.resolve(name),
          headers: {
            'Content-Type': 'application/json',
            if (token != null) 'Authorization': 'Bearer $token',
          },
          body: jsonEncode({'data': data}),
        )
        .timeout(const Duration(seconds: 20));
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    if (body['error'] case {'status': final String code}) {
      throw StateError(switch (code) {
        'UNAUTHENTICATED' => '로그인 정보와 학생 활성 상태를 확인해주세요.',
        'PERMISSION_DENIED' => '해당 학원을 관리할 권한이 없습니다.',
        'RESOURCE_EXHAUSTED' => '학생 이용 한도에 도달했습니다.',
        'FAILED_PRECONDITION' =>
          _billingOperator
              ? '이용 기간 종료 여부, 계약 요금 설정, 청구서 상태와 입금액을 확인해주세요.'
              : '학원 이용 기간을 확인해주세요.',
        'NOT_FOUND' => _billingOperator ? '청구서 ID를 확인해주세요.' : '학생 ID를 확인해주세요.',
        'INVALID_ARGUMENT' => '입력한 값을 확인해주세요.',
        _ => '요청을 처리하지 못했습니다.',
      });
    }
    return body['result'] as Map<String, dynamic>;
  }

  Future<void> _run(Future<String> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final message = await action();
      if (mounted) setState(() => _message = message);
    } catch (error) {
      if (mounted) {
        setState(
          () =>
              _message =
                  error is StateError
                      ? error.message
                      : '요청에 실패했습니다. 연결 및 로그인 정보를 확인해주세요.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String> _teacherLogin() async {
    if (widget.local) {
      await _auth.signInWithEmailAndPassword(
        email: _email.text.trim(),
        password: _password.text,
      );
      _password.clear();
    } else if (kIsWeb) {
      await _auth.signInWithPopup(GoogleAuthProvider());
    } else {
      const client = String.fromEnvironment('LMS_GOOGLE_SERVER_CLIENT_ID');
      final account =
          await GoogleSignIn(
            serverClientId: client.isEmpty ? null : client,
          ).signIn();
      if (account == null) return '로그인을 취소했습니다.';
      final credentials = await account.authentication;
      await _auth.signInWithCredential(
        GoogleAuthProvider.credential(
          accessToken: credentials.accessToken,
          idToken: credentials.idToken,
        ),
      );
    }
    return '로그인했습니다.';
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    bool secret = false,
    bool pin = false,
    bool amount = false,
  }) => Padding(
    // 로그인과 학생 관리 화면 사이에서 이전 입력 상태를 재사용하지 않는다.
    key: ObjectKey(controller),
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      controller: controller,
      enabled: !_busy,
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
      ),
      obscureText: secret,
      keyboardType: pin || amount ? TextInputType.number : null,
      inputFormatters:
          pin
              ? [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(4),
              ]
              : amount
              ? [FilteringTextInputFormatter.digitsOnly]
              : null,
    ),
  );

  Future<String> _finalizeInvoice() async {
    final invoice = await _call('finalizeLmsInvoice', {
      'academyId': _academy.text.trim(),
    });
    if (mounted) {
      _invoiceId.text = invoice['invoiceId'] as String;
      _received.clear();
    }
    final amount = NumberFormat.decimalPattern(
      'ko_KR',
    ).format(invoice['amount']);
    return '청구서 ${invoice['invoiceId']} · $amount원';
  }

  Future<String> _confirmPayment() async {
    final academyId = _academy.text.trim();
    final invoiceId = _invoiceId.text.trim();
    final received = int.tryParse(_received.text);
    if (academyId.isEmpty || invoiceId.isEmpty || received == null) {
      throw StateError('학원 ID, 청구서 ID, 실제 입금액을 입력해주세요.');
    }
    final amount = NumberFormat.decimalPattern('ko_KR').format(received);
    final approved = await showDialog<bool>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: const Text('입금 확인 및 이용 기간 연장'),
            content: Text('학원 $academyId의 청구서 $invoiceId에 $amount원이 입금되었나요?'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('취소'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('입금 확인'),
              ),
            ],
          ),
    );
    if (approved != true || !mounted) return '입금 확인을 취소했습니다.';
    final result = await _call('confirmLmsPayment', {
      'academyId': academyId,
      'invoiceId': invoiceId,
      'receivedAmount': received,
    });
    final kst = DateTime.fromMillisecondsSinceEpoch(
      result['endsAt'] as int,
      isUtc: true,
    ).add(const Duration(hours: 9));
    final end = DateFormat('yyyy-MM-dd HH:mm').format(kst);
    return '입금 확인 완료 · 이용 종료 $end (한국시간)';
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        _billingOperator
            ? 'LMS 청구 관리'
            : _teacher
            ? 'LMS 학생 관리'
            : '학생 로그인',
      ),
    ),
    body: StreamBuilder<User?>(
      initialData: _auth.currentUser,
      stream: _auth.authStateChanges(),
      builder: (context, snapshot) {
        final signedIn = snapshot.data != null;
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(24),
              children: [
                if (_teacher && !signedIn) ...[
                  if (widget.local) ...[
                    _field(_email, '테스트 관리자 이메일'),
                    _field(_password, '비밀번호', secret: true),
                  ],
                  FilledButton(
                    onPressed: _busy ? null : () => _run(_teacherLogin),
                    child: const Text('관리자 로그인'),
                  ),
                ] else if (_billingOperator) ...[
                  _field(_academy, '학원 ID'),
                  FilledButton(
                    onPressed: _busy ? null : () => _run(_finalizeInvoice),
                    child: const Text('청구서 확정'),
                  ),
                  const SizedBox(height: 16),
                  _field(_invoiceId, '청구서 ID'),
                  _field(_received, '실제 입금액(원)', amount: true),
                  OutlinedButton(
                    onPressed: _busy ? null : () => _run(_confirmPayment),
                    child: const Text('입금 확인 및 연장'),
                  ),
                ] else if (_teacher || !signedIn) ...[
                  _field(_academy, _teacher ? '학원 ID' : '학원 코드'),
                  _field(_student, '학생 ID'),
                  _field(_pin, '학생 PIN', secret: true, pin: true),
                  if (_teacher) ...[
                    FilledButton(
                      onPressed:
                          _busy
                              ? null
                              : () => _run(() async {
                                await _call('setLmsStudentPin', {
                                  'academyId': _academy.text.trim(),
                                  'studentId': _student.text.trim(),
                                  'pin': _pin.text,
                                });
                                _pin.clear();
                                return '학생 PIN을 저장했습니다.';
                              }),
                      child: const Text('PIN 설정·재설정'),
                    ),
                    for (final active in [true, false])
                      OutlinedButton(
                        onPressed:
                            _busy
                                ? null
                                : () => _run(() async {
                                  final result = await _call(
                                    'updateLmsStudentActivation',
                                    {
                                      'academyId': _academy.text.trim(),
                                      'studentId': _student.text.trim(),
                                      'active': active,
                                    },
                                  );
                                  if (result['decision'] == 'unchanged') {
                                    return '학생 상태가 이미 설정되어 있습니다.';
                                  }
                                  return active
                                      ? '학생을 활성화했습니다.'
                                      : '학생을 비활성화했습니다.';
                                }),
                        child: Text(active ? '학생 활성화' : '학생 비활성화'),
                      ),
                  ] else
                    FilledButton(
                      onPressed:
                          _busy
                              ? null
                              : () => _run(() async {
                                final result = await _call('loginLmsStudent', {
                                  'academyCode': _academy.text.trim(),
                                  'studentId': _student.text.trim(),
                                  'pin': _pin.text,
                                }, authenticated: false);
                                await _auth.signInWithCustomToken(
                                  result['token'] as String,
                                );
                                _pin.clear();
                                return '학생 계정으로 로그인했습니다.';
                              }),
                      child: const Text('학생 로그인'),
                    ),
                ] else
                  const Text('학생 계정으로 로그인되어 있습니다.'),
                if (signedIn)
                  TextButton(
                    onPressed:
                        _busy
                            ? null
                            : () => _run(() async {
                              await _auth.signOut();
                              return '로그아웃했습니다.';
                            }),
                    child: const Text('로그아웃'),
                  ),
                if (_busy) const LinearProgressIndicator(),
                if (_message != null) Text(_message!),
              ],
            ),
          ),
        );
      },
    ),
  );
}
