// Razorpay sends the customer back here (POST) after the UPI app payment.
// We verify the signature, unlock the contact, then open the jobs page automatically.
const { E, ready, hmac, same, confirmPaid } = require('./_job');
const read = req => new Promise(r => { if (req.body && typeof req.body === 'object' && !Buffer.isBuffer(req.body)) return r(req.body);
  let s = typeof req.body === 'string' ? req.body : Buffer.isBuffer(req.body) ? req.body.toString() : null;
  if (s !== null) return r(Object.fromEntries(new URLSearchParams(s)));
  let d = ''; req.on('data', c => d += c); req.on('end', () => r(Object.fromEntries(new URLSearchParams(d)))) });
module.exports = async (req, res) => {
  const go = u => { res.statusCode = 303; res.setHeader('Location', u); res.setHeader('Cache-Control', 'no-store'); res.end() };
  if (!ready()) return go('/jobs?paid=0');
  try {
    const b = await read(req);
    const oid = b.razorpay_order_id, pay = b.razorpay_payment_id, sig = b.razorpay_signature;
    if (!oid || !pay || !sig) return go('/jobs?paid=0');
    if (!same(hmac(E.RAZORPAY_KEY_SECRET, oid + '|' + pay), sig)) return go('/jobs?paid=0');
    const p = await confirmPaid(oid, pay);
    go(p ? `/jobs?open=${p.post_id}&paid=1` : '/jobs?paid=0');
  } catch (e) { go('/jobs?paid=pending') }
};
