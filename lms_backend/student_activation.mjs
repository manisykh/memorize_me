import { HttpsError } from 'firebase-functions/v2/https';
import { activationDecision, baseAmount } from './billing.mjs';

export async function setStudentActive(db, { uid, academyId, studentId, active, now }) {
  if (!uid) throw new HttpsError('unauthenticated', 'Sign in first');
  const validId = (id) => typeof id === 'string' && /^[\w-]{1,128}$/.test(id);
  if (!validId(academyId) || !validId(studentId) || typeof active !== 'boolean') {
    throw new HttpsError('invalid-argument', 'Invalid student activation request');
  }

  const academy = db.collection('academies').doc(academyId);
  const student = academy.collection('students').doc(studentId);
  const billing = academy.collection('billing').doc('current');
  const audit = academy.collection('studentStatusHistory').doc();

  return db.runTransaction(async (tx) => {
    const academySnapshot = await tx.get(academy);
    if (academySnapshot.data()?.ownerUid !== uid) {
      throw new HttpsError('permission-denied', 'Academy owner access required');
    }
    const [studentSnapshot, billingSnapshot] = await Promise.all([tx.get(student), tx.get(billing)]);
    if (!studentSnapshot.exists) throw new HttpsError('not-found', 'Student not found');
    const contract = billingSnapshot.data();
    if (!contract || !['trial', 'paid'].includes(contract.status) ||
        contract.pendingInvoiceId || !validId(contract.periodId) ||
        contract.endsAt?.toMillis() <= now.toMillis() ||
        !contract.endsAt) {
      throw new HttpsError('failed-precondition', 'Subscription is inactive');
    }
    if (studentSnapshot.data().isActive === active) return { decision: 'unchanged' };

    const periods = academy.collection('billingPeriods');
    const current = periods.doc(contract.periodId).collection('students').doc(studentId);
    const billingType = contract.status === 'trial' ? 'flatMonthly' : contract.billingType;
    const existing = (await tx.get(current)).data();
    let decision = 'deactivated';
    if (active) {
      const previous = contract.previousPeriodId
        ? (await tx.get(periods.doc(contract.previousPeriodId).collection('students').doc(studentId))).data()
        : null;
      decision = activationDecision({
        billingType,
        studentLimit: contract.studentLimit,
        usedSeatCount: contract.usedSeatCount,
        alreadyHasSeat: existing?.hasSeat,
        alreadyCharged: existing?.charged,
        usedPreviousPeriod: previous?.granted,
      });
      if (decision === 'limitReached') throw new HttpsError('resource-exhausted', 'Student limit reached');

      // 동일 학생의 좌석과 정산 내역을 주기별 한 문서로 관리한다.
      const seat = decision === 'assignSeat';
      const adjustment = decision === 'chargeAdjustment';
      const amount = adjustment
        ? baseAmount({ billingType, unitPrice: contract.unitPrice, activeStudentCount: 1 })
        : 0;
      tx.set(current, {
        granted: true,
        hasSeat: seat || existing?.hasSeat === true,
        charged: adjustment || existing?.charged === true,
        adjustmentAmount: adjustment ? amount : existing?.adjustmentAmount ?? 0,
      }, { merge: true });
      if (seat) tx.update(billing, { usedSeatCount: contract.usedSeatCount + 1 });
    } else if (!existing) {
      // 시작일에 활성 상태로 인계된 학생은 기본 청구나 좌석 수에 이미 포함된다.
      tx.create(current, {
        granted: true, hasSeat: billingType === 'flatMonthly',
        charged: billingType === 'perStudent', adjustmentAmount: 0,
      });
    }
    tx.update(student, { isActive: active });
    tx.create(audit, { studentId, active, changedBy: uid, changedAt: now, periodId: contract.periodId });
    return { decision };
  });
}
