// Razorpay Dashboard > Webhooks: URL https://YOUR-SITE/api/pay-webhook, events: order.paid + payment.captured, secret = RAZORPAY_WEBHOOK_SECRET
// Backup auto-confirm: unlocks even if the customer closes the page right after paying.
const { E, json, hmac, same, confirmPaid } = require('./_job');
module.exports = async (req, res) => {
  if (req.method !== 'POST') return json(res, 405, { error: 'POST only' });
  if (!E.RAZORPAY_WEBHOOK_SECRET) return json(res, 500, { error: 'no secret' });
  const raw = await new Promise(r => { let d = ''; req.on('data', c => d += c); req.on('end', () => r(d)) });
  if (!same(hmac(E.RAZORPAY_WEBHOOK_SECRET, raw), req.headers['x-razorpay-signature'])) return json(res, 401, { error: 'bad signature' });
  try {
    const ev = JSON.parse(raw), pe = ev.payload && ev.payload.payment && ev.payload.payment.entity;
    if ((ev.event === 'payment.captured' || ev.event === 'order.paid') && pe && pe.order_id && pe.status === 'captured') await confirmPaid(pe.order_id, pe.id);
    json(res, 200, { ok: true });
  } catch (e) { json(res, 500, { error: 'failed' }) }
};
module.exports.config = { api: { bodyParser: false } };
