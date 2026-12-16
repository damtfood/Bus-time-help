// Shared helpers for the paid "unlock contact" flow (files starting with _ are not public endpoints).
// Vercel env: SUPABASE_URL, SUPABASE_ANON_KEY, SUPABASE_SERVICE_ROLE_KEY (secret!),
//             RAZORPAY_KEY_ID, RAZORPAY_KEY_SECRET, RAZORPAY_WEBHOOK_SECRET
const crypto = require('crypto');
const E = process.env;
const H = () => ({ apikey: E.SUPABASE_SERVICE_ROLE_KEY, Authorization: 'Bearer ' + E.SUPABASE_SERVICE_ROLE_KEY, 'Content-Type': 'application/json' });
const sb = (path, opt = {}) => fetch(`${E.SUPABASE_URL}/rest/v1/${path}`, { ...opt, headers: { ...H(), ...(opt.headers || {}) }, signal: AbortSignal.timeout(9000) });
const json = (res, code, o) => { res.statusCode = code; res.setHeader('Content-Type', 'application/json'); res.setHeader('Cache-Control', 'no-store'); res.end(JSON.stringify(o)) };
const ready = () => !!(E.SUPABASE_URL && E.SUPABASE_ANON_KEY && E.SUPABASE_SERVICE_ROLE_KEY && E.RAZORPAY_KEY_ID && E.RAZORPAY_KEY_SECRET);
const hmac = (secret, data) => crypto.createHmac('sha256', secret).update(data).digest('hex');
const same = (a, b) => { a = Buffer.from(String(a || '')); b = Buffer.from(String(b || '')); return a.length === b.length && crypto.timingSafeEqual(a, b) };

// who is calling? (checks the Supabase login token)
async function userFrom(auth) {
  if (!/^Bearer \S+$/.test(auth || '')) return null;
  const r = await fetch(`${E.SUPABASE_URL}/auth/v1/user`, { headers: { apikey: E.SUPABASE_ANON_KEY, Authorization: auth }, signal: AbortSignal.timeout(8000) });
  if (!r.ok) return null;
  const u = await r.json();
  return u && u.id ? { id: u.id, email: (u.email || '').toLowerCase(), name: (u.user_metadata && u.user_metadata.full_name) || '' } : null;
}

// money is paid -> mark payment paid + unlock the post for that user. Safe to run many times.
async function confirmPaid(orderId, paymentId) {
  const r = await sb(`job_payments?rzp_order_id=eq.${encodeURIComponent(orderId)}&select=*`);
  const p = r.ok ? (await r.json())[0] : null;
  if (!p) return null;
  if (p.status !== 'paid') {
    await sb(`job_payments?id=eq.${p.id}`, { method: 'PATCH', body: JSON.stringify({ status: 'paid', rzp_payment_id: paymentId || null, paid_at: new Date().toISOString() }) });
  }
  await sb('job_unlocks?on_conflict=user_id,post_id', { method: 'POST', headers: { Prefer: 'resolution=ignore-duplicates,return=minimal' }, body: JSON.stringify({ user_id: p.user_id, post_id: p.post_id, payment_id: p.id }) });
  return p;
}
module.exports = { E, sb, json, ready, hmac, same, userFrom, confirmPaid };
