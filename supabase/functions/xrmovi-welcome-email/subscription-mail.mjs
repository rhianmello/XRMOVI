const notices = {
  trial_started: [
    'Seu teste XRMOVI Pro começou',
    'O teste inclui sete dias de recursos Pro. Ao terminar, você pode continuar no Free.',
  ],
  trial_ended: [
    'Seu teste Pro terminou. Continue no XRMOVI Free',
    'Você pode continuar usando uma empresa, até três veículos e três motoristas ativos. Seus registros continuam disponíveis conforme os limites do Free.',
  ],
  payment: [
    'Pagamento XRMOVI confirmado',
    'Recebemos a confirmação do provedor. Confira a vigência e a liberação dos recursos Pro em Minha assinatura.',
  ],
  returned_free: [
    'Sua conta voltou ao XRMOVI Free',
    'O período pago terminou. Seu histórico permanece cadastrado. Em Minha assinatura você pode conferir os limites e escolher os registros que ficam ativos.',
  ],
};

export async function sendSubscriptionNotices({ rpc, from, apiKey, fetchImpl = fetch }) {
  const { data, error } = await rpc('xrmovi_subscription_mail_claim', { p_limit: 3 });
  if (error) return { status: 'unavailable', sent: 0, retries: 0 };
  const result = { status: 'processed', sent: 0, retries: 0 };
  for (const delivery of data || []) {
    const notice = Object.hasOwn(notices, delivery.kind) ? notices[delivery.kind] : null;
    let sent = false;
    if (notice) {
      const [subject, body] = notice;
      try {
        const response = await fetchImpl('https://api.resend.com/emails', {
          method: 'POST',
          headers: {
            Authorization: 'Bearer ' + apiKey,
            'Content-Type': 'application/json',
            'Idempotency-Key': 'xrmovi-subscription-' + delivery.id,
          },
          body: JSON.stringify({
            from, to: [delivery.email], subject,
            html: '<p>' + body + '</p><p><a href="https://xrmovi.com.br/v3/#subscription">Abrir Minha assinatura</a></p>',
          }),
          signal: AbortSignal.timeout(12000),
        });
        const receipt = response.ok ? await response.json() : null;
        sent = typeof receipt?.id === 'string' && receipt.id.length > 0;
      } catch {
        sent = false;
      }
    }
    const done = await rpc('xrmovi_subscription_mail_finish', { p_id: delivery.id, p_lease: delivery.lease, p_sent: sent });
    if (sent && done.data === true && !done.error) result.sent++;
    else result.retries++;
  }
  return result;
}
