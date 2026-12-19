import { randomUUID } from 'node:crypto';
import test from 'node:test';
import assert from 'node:assert/strict';

const project = 'demo-memorize-lms';
const authHost = process.env.FIREBASE_AUTH_EMULATOR_HOST;
const dbHost = process.env.FIRESTORE_EMULATOR_HOST;
if (!authHost || !dbHost) throw new Error('Run via Firebase emulators:exec');

async function signUp() {
  const result = await fetch(
    `http://${authHost}/identitytoolkit.googleapis.com/v1/accounts:signUp?key=demo`,
    {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ returnSecureToken: true }),
    },
  );
  assert.equal(result.status, 200);
  return result.json();
}

function document(path, token, fields) {
  return fetch(`http://${dbHost}/v1/projects/${project}/databases/(default)/documents/${path}`, {
    method: fields ? 'PATCH' : 'GET',
    headers: {
      ...(token && { Authorization: `Bearer ${token}` }),
      'Content-Type': 'application/json',
    },
    body: fields && JSON.stringify({ fields }),
  });
}

test('학원 서류, 학생 기록, 청구 데이터의 직접 접근을 제한한다', async () => {
  const [owner, student, stranger, admin] = await Promise.all(
    Array.from({ length: 4 }, signUp),
  );
  const academy = `academies/${randomUUID()}`;
  const pupil = `${academy}/students/student1`;
  const billing = `${academy}/billing/current`;
  const active = { booleanValue: true };
  const studentFields = { authUid: { stringValue: student.localId }, isActive: active };
  for (const [path, fields] of [
    [academy, { ownerUid: { stringValue: owner.localId } }],
    [pupil, studentFields],
    [billing, { studentLimit: { integerValue: '50' } }],
    [`platformAdmins/${admin.localId}`, { isActive: active }],
  ]) {
    assert.equal((await document(path, 'owner', fields)).status, 200);
  }

  for (const [path, token, expected] of [
    [academy, owner.idToken, 200],
    [academy, stranger.idToken, 403],
    [pupil, student.idToken, 200],
    [pupil, owner.idToken, 200],
    [pupil, stranger.idToken, 403],
    [pupil, admin.idToken, 403],
    [billing, owner.idToken, 200],
    [billing, admin.idToken, 200],
    [billing, student.idToken, 403],
    [billing, undefined, 403],
  ]) {
    assert.equal((await document(path, token)).status, expected, path);
  }
  assert.equal((await document(billing, owner.idToken, {})).status, 403);
  assert.equal((await document(pupil, admin.idToken, studentFields)).status, 403);
  assert.equal((await document(pupil, 'owner', {
    ...studentFields, isActive: { booleanValue: false },
  })).status, 200);
  assert.equal((await document(pupil, student.idToken)).status, 403);
});
