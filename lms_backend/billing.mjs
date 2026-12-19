export const DEFAULT_STUDENT_LIMIT = 50;

// 기준일 확정 인원은 명단 변경과 관계없이 같은 단가로 계산한다.
export function baseAmount({ billingType, unitPrice, activeStudentCount }) {
  if (!Number.isSafeInteger(unitPrice) || unitPrice < 0 ||
      !Number.isSafeInteger(activeStudentCount) || activeStudentCount < 0) {
    throw new RangeError('Invalid billing amount or count');
  }
  if (billingType === 'flatMonthly') return unitPrice;
  if (billingType !== 'perStudent') throw new RangeError('Unknown billing type');
  const amount = unitPrice * activeStudentCount;
  if (!Number.isSafeInteger(amount)) throw new RangeError('Billing amount overflow');
  return amount;
}

// 좌석과 청구 기록 조회 및 갱신은 호출자가 같은 트랜잭션에서 수행한다.
export function activationDecision({
  billingType, studentLimit = DEFAULT_STUDENT_LIMIT, usedSeatCount,
  alreadyHasSeat, alreadyCharged, usedPreviousPeriod,
}) {
  if (billingType === 'flatMonthly') {
    if (alreadyHasSeat) return 'reuseSeat';
    return usedSeatCount < studentLimit ? 'assignSeat' : 'limitReached';
  }
  if (billingType !== 'perStudent') throw new RangeError('Unknown billing type');
  if (alreadyCharged) return 'alreadyCharged';
  return usedPreviousPeriod ? 'chargeAdjustment' : 'deferToNextPeriod';
}
