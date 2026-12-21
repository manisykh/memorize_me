import { initializeApp } from 'firebase-admin/app';
import { getAuth } from 'firebase-admin/auth';
import { getFirestore, Timestamp } from 'firebase-admin/firestore';
import { onCall } from 'firebase-functions/v2/https';
import { defineSecret } from 'firebase-functions/params';
import { setStudentActive } from './student_activation.mjs';
import { loginStudent, setStudentPin } from './student_pin.mjs';
import { confirmPayment, finalizeInvoice } from './invoices.mjs';

initializeApp();
const pinSecret = defineSecret('LMS_PIN_SECRET');
const pinOptions = { region: 'asia-northeast3', secrets: [pinSecret] };

export const loginLmsStudent = onCall(pinOptions, (request) =>
  loginStudent(getFirestore(), getAuth(), {
    academyCode: request.data?.academyCode,
    studentId: request.data?.studentId,
    pin: request.data?.pin,
    secret: pinSecret.value(),
  }),
);

export const setLmsStudentPin = onCall(pinOptions, async (request) => {
  await setStudentPin(getFirestore(), getAuth(), {
    ...request.data, uid: request.auth?.uid, secret: pinSecret.value(),
  });
  return { saved: true };
});

export const updateLmsStudentActivation = onCall({ region: 'asia-northeast3' }, (request) =>
  setStudentActive(getFirestore(), {
    uid: request.auth?.uid,
    academyId: request.data?.academyId,
    studentId: request.data?.studentId,
    active: request.data?.active,
    now: Timestamp.now(),
  }),
);

export const finalizeLmsInvoice = onCall({ region: 'asia-northeast3' }, (request) =>
  finalizeInvoice(getFirestore(), {
    uid: request.auth?.uid, academyId: request.data?.academyId, now: Timestamp.now(),
  }),
);

export const confirmLmsPayment = onCall({ region: 'asia-northeast3' }, (request) =>
  confirmPayment(getFirestore(), {
    uid: request.auth?.uid, academyId: request.data?.academyId, invoiceId: request.data?.invoiceId,
    receivedAmount: request.data?.receivedAmount, now: Timestamp.now(),
  }),
);
