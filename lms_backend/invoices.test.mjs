import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import test from 'node:test';
import { initializeApp } from 'firebase-admin/app';
import { getFirestore, Timestamp } from 'firebase-admin/firestore';
import { confirmPayment, finalizeInvoice } from './invoices.mjs';
import { setStudentActive } from './student_activation.mjs';

const projectId = 'demo-memorize-lms';
if (!process.env.FIRESTORE_EMULATOR_HOST || !process.env.FIREBASE_AUTH_EMULATOR_HOST) {
  throw new Error('Run with all three Firebase emulators');
}
const db = getFirestore(initializeApp({ projectId }));
const authUrl = `http://${process.env.FIREBASE_AUTH_EMULATOR_HOST}/identitytoolkit.googleapis.com/v1/accounts:signUp?key=demo`;
const functionsUrl = `http://127.0.0.1:5101/${projectId}/asia-northeast3/`;

async function post(url, data, token) {
  const response = await fetch(url, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', ...(token && { Authorization: `Bearer ${token}` }) },
    body: JSON.stringify(data),
  });
  return response.json();
}

async function academyFixture({ ownerUid, endsAt, ...terms }) {
  const academy = db.collection('academies').doc(randomUUID());
  const contract = academy.collection('billing').doc('current');
  const students = academy.collection('students');
  await Promise.all([
    academy.set({ ownerUid }),
    contract.set({ status: 'paid', periodId: 'outgoing', endsAt, ...terms }),
    students.doc('one').set({ isActive: true }),
    students.doc('two').set({ isActive: true }),
    students.doc('three').set({ isActive: false }),
  ]);
  return { academy, contract };
}

test('Callable 청구 확정과 입금 확인은 운영자만 가능하고 동시 요청에도 한 번만 연장된다', async () => {
  const [operator, owner] = await Promise.all([
    post(authUrl, { returnSecureToken: true }), post(authUrl, { returnSecureToken: true }),
  ]);
  assert.ok(operator.localId && owner.localId);
  await db.doc(`platformAdmins/${operator.localId}`).set({ isActive: true });
  const expired = Timestamp.fromMillis(Date.now() - 60_000);
  const { academy, contract } = await academyFixture({
    ownerUid: owner.localId, endsAt: expired, billingType: 'perStudent', unitPrice: 2000,
  });
  await academy.collection('billingPeriods').doc('outgoing').collection('students')
    .doc('three').set({ granted: true, charged: true, adjustmentAmount: 2000 });
  const data = { academyId: academy.id };
  const call = (name, fields, token = operator.idToken) =>
    post(functionsUrl + name, { data: { ...data, ...fields } }, token);

  assert.equal((await call('finalizeLmsInvoice', {}, owner.idToken)).error.status, 'PERMISSION_DENIED');
  const issued = await Promise.all([call('finalizeLmsInvoice'), call('finalizeLmsInvoice')]);
  for (const { result } of issued) {
    assert.deepEqual(result, { invoiceId: 'outgoing', amount: 6000, paymentStatus: 'unpaid' });
  }
  const invoice = { invoiceId: 'outgoing', receivedAmount: 6000 };
  assert.equal((await call('confirmLmsPayment', invoice, owner.idToken)).error.status, 'PERMISSION_DENIED');
  assert.equal((await call('confirmLmsPayment', { ...invoice, receivedAmount: 5999 })).error.status, 'FAILED_PRECONDITION');
  assert.equal((await contract.get()).data().endsAt.toMillis(), expired.toMillis());
  const payments = await Promise.all([call('confirmLmsPayment', invoice), call('confirmLmsPayment', invoice)]);
  for (const { result } of payments) assert.equal(result.paymentStatus, 'paid');
  assert.deepEqual(payments[0].result, payments[1].result);
  const current = (await contract.get()).data();
  assert.equal(current.previousPeriodId, 'outgoing');
  assert.equal(current.endsAt.toMillis(), payments[0].result.endsAt);
  assert.ok(current.startsAt.toMillis() > expired.toMillis());

  const activate = (studentId, active) => setStudentActive(db, {
    uid: owner.localId, academyId: academy.id, studentId, active, now: Timestamp.now(),
  });
  await activate('one', false);
  assert.equal((await activate('one', true)).decision, 'alreadyCharged');
  assert.equal((await activate('three', true)).decision, 'chargeAdjustment');
  assert.deepEqual((await call('confirmLmsPayment', invoice)).result, payments[0].result);
});

test('정액 요금은 활성 인원과 무관하며 월말 기준일과 이월 좌석을 유지한다', async () => {
  const operator = randomUUID();
  await db.doc(`platformAdmins/${operator}`).set({ isActive: true });
  const endsAt = Timestamp.fromDate(new Date('2027-02-28T00:00:00+09:00'));
  const { academy, contract } = await academyFixture({
    ownerUid: 'school-owner', endsAt, billingType: 'flatMonthly', unitPrice: 99000,
    studentLimit: 2, billingAnchorDay: 31,
  });
  const data = { uid: operator, academyId: academy.id, now: endsAt };
  await assert.rejects(finalizeInvoice(db, {
    ...data, now: Timestamp.fromMillis(endsAt.toMillis() - 1),
  }), { code: 'failed-precondition' });
  const draft = await finalizeInvoice(db, data);
  assert.equal(draft.amount, 99000);
  const confirmed = await confirmPayment(db, {
    ...data, invoiceId: draft.invoiceId, receivedAmount: 99000,
  });
  assert.equal(confirmed.endsAt, Date.parse('2027-03-31T00:00:00+09:00'));
  assert.equal((await contract.get()).data().usedSeatCount, 2);
  const activate = (studentId, active) => setStudentActive(db, {
    uid: 'school-owner', academyId: academy.id, studentId, active, now: endsAt,
  });
  await activate('one', false);
  await assert.rejects(activate('three', true), { code: 'resource-exhausted' });
  assert.equal((await activate('one', true)).decision, 'reuseSeat');
});
