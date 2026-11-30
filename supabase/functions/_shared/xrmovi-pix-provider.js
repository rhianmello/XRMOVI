export const DEFAULT_XRMOVI_COLLECTOR = 10284642;

export function isRecipientPixPayment(payment, providerId, collectorId) {
  return String(payment?.id ?? '') === String(providerId)
    && payment.payment_method_id === 'pix'
    && payment.currency_id === 'BRL'
    && payment.live_mode === true
    && Number(payment.collector_id) === collectorId;
}

export function matchesPixIntent(payment, intent) {
  const transactionAmount = Number(payment?.transaction_amount);
  const expectedAmount = Number(intent?.amount);
  return String(payment?.external_reference ?? '') === String(intent?.id ?? '')
    && Boolean(intent?.id)
    && Number.isFinite(transactionAmount)
    && Number.isFinite(expectedAmount)
    && expectedAmount > 0
    && Math.abs(transactionAmount - expectedAmount) < 0.009;
}

export function isUnpaidTerminalPix(status) {
  return status === 'cancelled' || status === 'rejected';
}
