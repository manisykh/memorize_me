import { randomBytes, scrypt, timingSafeEqual } from 'node:crypto';
import { promisify } from 'node:util';
import { HttpsError } from 'firebase-functions/v2/https';

const derive = promisify(scrypt);
const validId = (value) => typeof value === 'string' && /^[\w-]{1,128}$/.test(value);
const validPin = (value) => typeof value === 'string' && /^\d{4}$/.test(value);
const invalidLogin = () => new HttpsError('unauthenticated', 'Invalid student credentials');

async function pinHash(pin, secret, salt) {
  if (!secret || secret.length < 32) throw new HttpsError('internal', 'PIN service is not configured');
  return derive(`${pin}:${secret}`, salt, 32);
}

export async function setStudentPin(db, auth, { uid, academyId, studentId, pin, secret }) {
  if (!uid) throw invalidLogin();
  if (!validId(academyId) || !validId(studentId) || !validPin(pin)) {
    throw new HttpsError('invalid-argument', 'Invalid student ID or PIN');
  }
  const academy = db.doc(`academies/${academyId}`);
  const student = academy.collection('students').doc(studentId);
  const credentials = academy.collection('studentCredentials').doc(studentId);
  const salt = randomBytes(16).toString('hex');
  if ((await academy.get()).data()?.ownerUid !== uid) {
    throw new HttpsError('permission-denied', 'Academy owner access required');
  }
  const hash = (await pinHash(pin, secret, salt)).toString('hex');
  const newAuthUid = `lms-student-${randomBytes(20).toString('hex')}`;
  const previousUid = await db.runTransaction(async (tx) => {
    const [school, profile] = await Promise.all([tx.get(academy), tx.get(student)]);
    if (school.data()?.ownerUid !== uid) throw new HttpsError('permission-denied', 'Academy owner access required');
    if (!profile.exists) throw new HttpsError('not-found', 'Student not found');
    // PIN 재설정 직후부터 이전 UID로는 학생 기록에 접근할 수 없다.
    tx.update(student, { authUid: newAuthUid });
    tx.set(credentials, { salt, hash, attempts: 0, windowStartedAt: 0 });
    return profile.data().authUid;
  });
  if (previousUid?.startsWith('lms-student-')) {
    try {
      await auth.revokeRefreshTokens(previousUid);
    } catch (error) {
      if (error.code !== 'auth/user-not-found') throw error;
    }
  }
}

export async function loginStudent(db, auth, { academyCode, studentId, pin, secret, now = Date.now() }) {
  if (!validId(academyCode) || !validId(studentId) || !validPin(pin)) throw invalidLogin();
  const academyId = (await db.doc(`academyCodes/${academyCode}`).get()).data()?.academyId;
  if (!validId(academyId)) throw invalidLogin();
  const student = db.doc(`academies/${academyId}/students/${studentId}`);
  const credential = db.doc(`academies/${academyId}/studentCredentials/${studentId}`);
  // 병렬 로그인도 인증 시도 횟수를 우회할 수 없도록 먼저 한 자리를 예약한다.
  const attempt = await db.runTransaction(async (tx) => {
    const [profile, stored] = await Promise.all([tx.get(student), tx.get(credential)]);
    const user = profile.data();
    const record = stored.data();
    if (!user?.isActive || !user.authUid || !record) return null;
    const inWindow = now - record.windowStartedAt < 15 * 60_000;
    if (inWindow && record.attempts >= 5) return null;
    tx.update(credential, {
      attempts: inWindow ? record.attempts + 1 : 1,
      windowStartedAt: inWindow ? record.windowStartedAt : now,
    });
    return { ...record, authUid: user.authUid };
  });
  if (!attempt || !timingSafeEqual(
    await pinHash(pin, secret, attempt.salt),
    Buffer.from(attempt.hash, 'hex'),
  )) throw invalidLogin();
  await db.runTransaction(async (tx) => {
    const [profile, stored] = await Promise.all([tx.get(student), tx.get(credential)]);
    if (!profile.data()?.isActive || profile.data().authUid !== attempt.authUid ||
        stored.data()?.salt !== attempt.salt) throw invalidLogin();
    tx.update(credential, { attempts: 0, windowStartedAt: 0 });
  });
  return { token: await auth.createCustomToken(attempt.authUid), academyId, studentId };
}
