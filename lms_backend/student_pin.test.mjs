import test from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { initializeApp } from 'firebase-admin/app';
import { getFirestore, Timestamp } from 'firebase-admin/firestore';

const projectId = 'demo-memorize-lms';
if (!process.env.FIRESTORE_EMULATOR_HOST || !process.env.FIREBASE_AUTH_EMULATOR_HOST) {
  throw new Error('Run with all three Firebase emulators');
}
const db = getFirestore(initializeApp({ projectId }));
const authApi = `http://${process.env.FIREBASE_AUTH_EMULATOR_HOST}/identitytoolkit.googleapis.com/v1/`;
const functions = `http://127.0.0.1:5101/${projectId}/asia-northeast3/`;

async function post(url, body, token) {
  const response = await fetch(url, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', ...(token && { Authorization: `Bearer ${token}` }) },
    body: JSON.stringify(body),
  });
  return response.json();
}

test('PIN 설정과 로그인, 관리자 활성화 요청을 실제 Callable 경로로 검증한다', async () => {
  const id = randomUUID();
  const owner = await post(`${authApi}accounts:signUp?key=demo`, { returnSecureToken: true });
  const academy = db.doc(`academies/${id}`);
  const student = academy.collection('students').doc('student_1');
  await Promise.all([
    academy.set({ ownerUid: owner.localId }),
    student.set({ isActive: false }),
    db.doc(`academyCodes/${id}`).set({ academyId: id }),
    academy.collection('billing').doc('current').set({
      periodId: 'current', status: 'trial', usedSeatCount: 0,
      endsAt: Timestamp.fromMillis(Date.now() + 60_000),
    }),
  ]);
  const call = (name, data, token) => post(functions + name, { data }, token);
  const identity = { academyId: id, studentId: student.id };
  const login = { academyCode: id, studentId: student.id, pin: '0420' };
  assert.deepEqual((await call('setLmsStudentPin', { ...identity, pin: login.pin }, owner.idToken)).result, { saved: true });
  assert.equal((await call('loginLmsStudent', login)).error.status, 'UNAUTHENTICATED');
  assert.equal((await call('updateLmsStudentActivation', { ...identity, active: true }, owner.idToken)).result.decision, 'assignSeat');
  assert.equal((await call('loginLmsStudent', { ...login, pin: '0430' })).error.status, 'UNAUTHENTICATED');
  const { token } = (await call('loginLmsStudent', login)).result;
  const signedIn = await post(`${authApi}accounts:signInWithCustomToken?key=demo`, { token, returnSecureToken: true });
  assert.ok(signedIn.idToken, signedIn.error?.message);
  const claims = JSON.parse(Buffer.from(signedIn.idToken.split('.')[1], 'base64url').toString());
  assert.equal(claims.sub, (await student.get()).data().authUid);
  assert.equal((await call('updateLmsStudentActivation', { ...identity, active: false }, signedIn.idToken)).error.status, 'PERMISSION_DENIED');
  assert.equal((await call('updateLmsStudentActivation', { ...identity, active: false }, owner.idToken)).result.decision, 'deactivated');
  assert.equal((await call('loginLmsStudent', login)).error.status, 'UNAUTHENTICATED');
  assert.equal((await call('updateLmsStudentActivation', { ...identity, active: true }, owner.idToken)).result.decision, 'reuseSeat');
  for (let count = 0; count < 5; count++) {
    assert.equal((await call('loginLmsStudent', { ...login, pin: '0430' })).error.status, 'UNAUTHENTICATED');
  }
  assert.equal((await call('loginLmsStudent', { ...login, now: 0 })).error.status, 'UNAUTHENTICATED');
  assert.equal((await call('setLmsStudentPin', { ...identity, pin: '0123' }, owner.idToken)).result.saved, true);
  assert.notEqual((await student.get()).data().authUid, claims.sub);
  assert.ok((await call('loginLmsStudent', { ...login, pin: '0123' })).result.token);
});
