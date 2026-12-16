// POST /api/job-order  {post_id}  (Authorization: Bearer <login token>)
// Creates a Razorpay order for "unlock contact of this post". The price is read on the server, never from the browser.
const { E, sb, json, ready, userFrom } = require('./_job');
module.exports = async (req, res) => {
  if (req.method !== 'POST') return json(res, 405, { error: 'POST only' });
  if (!ready()) return json(res, 500, { error: 'Payment is not configured yet' });
  let b = req.body; if (typeof b === 'string') { try { b = JSON.parse(b) } catch (e) { b = {} } }
  const pid = b && b.post_id;
  if (!/^[0-9a-f-]{36}$/i.test(pid || '')) return json(res, 400, { error: 'bad request' });
  try {
    const u = await userFrom(req.headers.authorization);
    if (!u) return json(res, 401, { error: 'Please login again' });
    const bl = await sb(`blocked_users?email=eq.${encodeURIComponent(u.email)}&select=email`);
    if (bl.ok && (await bl.json()).length) return json(res, 403, { error: 'Your account is blocked' });
    const pr = await sb(`job_posts?id=eq.${pid}&select=id,kind,title,user_id,status`);
    const post = pr.ok ? (await pr.json())[0] : null;
    if (!post || post.status !== 'approved') return json(res, 404, { error: 'Post not available' });
    if (post.user_id === u.id) return json(res, 400, { error: 'This is your own post' });
    const ur = await sb(`job_unlocks?user_id=eq.${u.id}&post_id=eq.${pid}&select=post_id`);
    if (ur.ok && (await ur.json()).length) return json(res, 200, { already: true });
    const sr = await sb(`settings?key=eq.${post.kind === 'job' ? 'job_fee_job' : 'job_fee_worker'}&select=value`);
    const fee = Math.round(Number(((sr.ok ? await sr.json() : [])[0] || {}).value));
    if (!(fee >= 1 && fee <= 5000)) return json(res, 500, { error: 'Fee is not set' });
    const paise = fee * 100;
    const o = await fetch('https://api.razorpay.com/v1/orders', {
      method: 'POST', signal: AbortSignal.timeout(10000),
      headers: { 'Content-Type': 'application/json', Authorization: 'Basic ' + Buffer.from(E.RAZORPAY_KEY_ID + ':' + E.RAZORPAY_KEY_SECRET).toString('base64') },
      body: JSON.stringify({ amount: paise, currency: 'INR', receipt: ('u' + Date.now().toString(36) + pid.slice(0, 8)).slice(0, 40), notes: { post_id: pid, user_id: u.id } })
    });
    if (!o.ok) return json(res, 502, { error: 'Payment gateway error' });
    const order = await o.json();
    const ins = await sb('job_payments', { method: 'POST', headers: { Prefer: 'return=minimal' }, body: JSON.stringify({ user_id: u.id, user_email: u.email, post_id: pid, amount_paise: paise, rzp_order_id: order.id }) });
    if (!ins.ok) return json(res, 500, { error: 'Could not save order' });
    json(res, 200, { key: E.RAZORPAY_KEY_ID, order_id: order.id, amount: paise, fee, title: post.title, email: u.email, name: u.name });
  } catch (e) { json(res, 500, { error: 'failed' }) }
};
