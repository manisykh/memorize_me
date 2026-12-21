import { randomUUID } from 'node:crypto';
import test from 'node:test';
import assert from 'node:assert/strict';
import { initializeApp } from 'firebase-admin/app';
import { getFirestore, Timestamp } from 'firebase-admin/firestore';
import { setStudentActive } from './student_activation.mjs';

if (!process.env.FIRESTORE_EMULATOR_HOST) throw new Error('Firestore emulator required');
const db = getFirestore(initializeApp({ projectId: 'demo-memorize-lms' }));

async function fixture(contract) {
  const academy = db.collection('academies').doc(randomUUID());
  const billing = academy.collection('billing').doc('current');
  const students = academy.collection('students');
  const now = Timestamp.now();
  await Promise.all([
    academy.set({ ownerUid: 'owner' }),
    billing.set({
      status: 'paid',
      periodId: 'current',
      previousPeriodId: 'previous',
      endsAt: Timestamp.fromMillis(now.toMillis() + 60_000),
      ...contract,
    }),
    students.doc('one').set({ isActive: false }),
    students.doc('two').set({ isActive: false }),
  ]);
  const activate = (studentId, active = true, uid = 'owner') =>
    setStudentActive(db, { uid, academyId: academy.id, studentId, active, now });
  return { academy, billing, activate };
}

test('마지막 좌석의 동시 활성화 중 한 건만 성공하고 확정한 좌석은 재사용한다', async () => {
  const { activate, billing } = await fixture({ billingType: 'flatMonthly', usedSeatCount: 49 });
  const ids = ['one', 'two'];
  const results = await Promise.allSettled(ids.map((id) => activate(id)));
  const winner = results.findIndex((item) => item.status === 'fulfilled');
  assert.equal(results.filter((item) => item.status === 'fulfilled').length, 1);
  assert.equal(results[1 - winner].reason.code, 'resource-exhausted');
  await activate(ids[winner], false);
  assert.deepEqual(await activate(ids[winner]), { decision: 'reuseSeat' });
  assert.equal((await billing.get()).data().usedSeatCount, 50);
});

test('재활성화 요청을 반복해도 동일 학생에게 당월 추가 요금을 한 번만 남긴다', async () => {
  const { activate, academy } = await fixture({ billingType: 'perStudent', unitPrice: 2000 });
  await db.doc(`${academy.path}/billingPeriods/previous/students/one`).set({ granted: true });
  await assert.rejects(activate('one', true, 'stranger'), { code: 'permission-denied' });
  assert.deepEqual(await activate('two'), { decision: 'deferToNextPeriod' });
  assert.deepEqual(await activate('one'), { decision: 'chargeAdjustment' });
  await activate('one', false);
  assert.deepEqual(await activate('one'), { decision: 'alreadyCharged' });
  assert.equal((await db.doc(`${academy.path}/billingPeriods/current/students/one`).get()).data().adjustmentAmount, 2000);
});
