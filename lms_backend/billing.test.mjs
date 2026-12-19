import test from 'node:test';
import assert from 'node:assert/strict';
import { activationDecision, baseAmount } from './billing.mjs';

test('정액제 기본 50석과 계약별 한도를 적용하고 기존 좌석은 재사용한다', () => {
  const full = { billingType: 'flatMonthly', usedSeatCount: 50 };
  assert.equal(activationDecision(full), 'limitReached');
  assert.equal(activationDecision({ ...full, studentLimit: 60 }), 'assignSeat');
  assert.equal(activationDecision({ ...full, alreadyHasSeat: true }), 'reuseSeat');
});

test('직전 주기 복귀만 추가 정산하고 당월 과금과 신규를 구분한다', () => {
  const returning = { billingType: 'perStudent', usedPreviousPeriod: true };
  assert.equal(activationDecision(returning), 'chargeAdjustment');
  assert.equal(activationDecision({ ...returning, alreadyCharged: true }), 'alreadyCharged');
  assert.equal(activationDecision({ ...returning, usedPreviousPeriod: false }), 'deferToNextPeriod');
});

test('기준일 인원과 계약 단가로 월 이용료를 계산한다', () => {
  assert.equal(baseAmount({ billingType: 'perStudent', unitPrice: 2000, activeStudentCount: 35 }), 70000);
  assert.equal(baseAmount({ billingType: 'flatMonthly', unitPrice: 99000, activeStudentCount: 35 }), 99000);
});
