import { randomUUID } from 'node:crypto';
import { AggregateField, Timestamp } from 'firebase-admin/firestore';
import { HttpsError } from 'firebase-functions/v2/https';
import { baseAmount, DEFAULT_STUDENT_LIMIT } from './billing.mjs';

const validId = (value) => typeof value === 'string' && /^[\w-]{1,128}$/.test(value);
const nonnegativeInteger = (value) => Number.isSafeInteger(value) && value >= 0;

function billingRefs(db, uid, academyId) {
  if (!uid) throw new HttpsError('unauthenticated', 'Sign in first');
  if (!validId(academyId)) throw new HttpsError('invalid-argument', 'Invalid academy ID');
  const academy = db.doc(`academies/${academyId}`);
  return {
    academy,
    admin: db.doc(`platformAdmins/${uid}`),
    contract: academy.collection('billing').doc('current'),
  };
}

async function requireOperator(tx, admin) {
  if ((await tx.get(admin)).data()?.isActive !== true) {
    throw new HttpsError('permission-denied', 'Platform operator access required');
  }
}

function invoiceResult(id, invoice) {
  return {
    invoiceId: id,
    amount: invoice.amount,
    paymentStatus: invoice.paymentStatus,
    ...(invoice.paidEndsAt && { endsAt: invoice.paidEndsAt.toMillis() }),
  };
}

export async function finalizeInvoice(db, { uid, academyId, now }) {
  const { academy, admin, contract } = billingRefs(db, uid, academyId);
  return db.runTransaction(async (tx) => {
    await requireOperator(tx, admin);
    const terms = (await tx.get(contract)).data();
    if (!terms || !validId(terms.periodId) || !terms.endsAt) {
      throw new HttpsError('failed-precondition', 'Billing period is not configured');
    }
    const invoiceRef = academy.collection('invoices').doc(terms.periodId);
    const existing = (await tx.get(invoiceRef)).data();
    if (existing) return invoiceResult(invoiceRef.id, existing);
    // 주기가 닫힌 후 명단과 추가 정산액을 같은 트랜잭션에서 확정한다.
    if (now.toMillis() < terms.endsAt.toMillis()) {
      throw new HttpsError('failed-precondition', 'Billing period is still open');
    }
    const { billingType, unitPrice, studentLimit = DEFAULT_STUDENT_LIMIT } = terms;
    if (!['flatMonthly', 'perStudent'].includes(billingType) || !nonnegativeInteger(unitPrice) ||
        (billingType === 'flatMonthly' && (!nonnegativeInteger(studentLimit) || !studentLimit))) {
      throw new HttpsError('failed-precondition', 'Renewal pricing is not configured');
    }
    const roster = await tx.get(academy.collection('students').where('isActive', '==', true).count());
    const activeStudentCount = roster.data().count;
    if (billingType === 'flatMonthly' && activeStudentCount > studentLimit) {
      throw new HttpsError('failed-precondition', 'Active roster exceeds seat limit');
    }
    const adjustments = await tx.get(academy.collection('billingPeriods').doc(terms.periodId)
      .collection('students').aggregate({ amount: AggregateField.sum('adjustmentAmount') }));
    const adjustmentAmount = adjustments.data().amount;
    const recurringAmount = baseAmount({ billingType, unitPrice, activeStudentCount });
    const amount = recurringAmount + adjustmentAmount;
    if (!nonnegativeInteger(adjustmentAmount) || !nonnegativeInteger(amount)) {
      throw new HttpsError('failed-precondition', 'Invalid invoice amount');
    }
    const invoice = {
      fromPeriodId: terms.periodId, billingType, unitPrice, studentLimit, activeStudentCount,
      baseAmount: recurringAmount, adjustmentAmount, amount, currency: 'KRW',
      paymentStatus: 'unpaid', finalizedAt: now, finalizedBy: uid,
    };
    tx.create(invoiceRef, invoice);
    tx.update(contract, { pendingInvoiceId: invoiceRef.id });
    return invoiceResult(invoiceRef.id, invoice);
  });
}

function kstDay(timestamp) {
  return new Date(timestamp.toMillis() + 9 * 60 * 60 * 1000).getUTCDate();
}

function kstDateIndex(timestamp) {
  return Math.floor((timestamp.toMillis() + 9 * 60 * 60 * 1000) / 86_400_000);
}

function addBillingMonth(start, anchorDay) {
  const offset = 9 * 60 * 60 * 1000;
  const date = new Date(start.toMillis() + offset);
  date.setUTCDate(1);
  date.setUTCMonth(date.getUTCMonth() + 1);
  const lastDay = new Date(Date.UTC(date.getUTCFullYear(), date.getUTCMonth() + 1, 0)).getUTCDate();
  date.setUTCDate(Math.min(anchorDay, lastDay));
  return Timestamp.fromMillis(date.getTime() - offset);
}

export async function confirmPayment(db, { uid, academyId, invoiceId, receivedAmount, now }) {
  const { academy, admin, contract } = billingRefs(db, uid, academyId);
  if (!validId(invoiceId) || !nonnegativeInteger(receivedAmount)) {
    throw new HttpsError('invalid-argument', 'Invoice ID and exact amount are required');
  }
  const invoiceRef = academy.collection('invoices').doc(invoiceId);
  const nextPeriodId = randomUUID();
  return db.runTransaction(async (tx) => {
    await requireOperator(tx, admin);
    const invoice = (await tx.get(invoiceRef)).data();
    if (!invoice) throw new HttpsError('not-found', 'Invoice not found');
    if (receivedAmount !== invoice.amount) {
      throw new HttpsError('failed-precondition', 'Received amount does not match invoice');
    }
    if (invoice.paymentStatus === 'paid') return invoiceResult(invoiceId, invoice);
    const current = (await tx.get(contract)).data();
    if (invoice.paymentStatus !== 'unpaid' || current?.pendingInvoiceId !== invoiceId ||
        current.periodId !== invoice.fromPeriodId || !current.endsAt) {
      throw new HttpsError('failed-precondition', 'Invoice does not match current contract');
    }
    const startsAt = now.toMillis() > current.endsAt.toMillis() ? now : current.endsAt;
    const sameBillingDate = kstDateIndex(startsAt) === kstDateIndex(current.endsAt);
    const anchorDay = sameBillingDate ? current.billingAnchorDay ?? kstDay(startsAt) : kstDay(startsAt);
    const endsAt = addBillingMonth(startsAt, anchorDay);
    tx.update(contract, {
      status: 'paid', previousPeriodId: current.periodId, periodId: nextPeriodId,
      pendingInvoiceId: null, startsAt, endsAt,
      billingType: invoice.billingType, unitPrice: invoice.unitPrice, studentLimit: invoice.studentLimit,
      usedSeatCount: invoice.billingType === 'flatMonthly' ? invoice.activeStudentCount : 0,
      billingAnchorDay: anchorDay,
    });
    const payment = { paymentStatus: 'paid', paidAt: now, paidBy: uid, receivedAmount,
      paidStartsAt: startsAt, paidEndsAt: endsAt, renewedPeriodId: nextPeriodId };
    tx.update(invoiceRef, payment);
    return invoiceResult(invoiceId, { ...invoice, ...payment });
  });
}
