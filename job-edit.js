// Shared "edit job post" popup (jobs.html, admin.html, admin-jobs.html)
window.editJob = function (sb, p, c, done) {
  const F = [['title','Title'],['category','Category'],['place','Place'],['salary','Salary'],['vacancies','Vacancies / Experience'],['description','Details'],
    ['contact_name','Contact name'],['phone','Phone'],['whatsapp','WhatsApp'],['address','Address'],['extra','Extra details']];
  const all = Object.assign({}, c || {}, p), g = document.createElement('dialog');
  g.style.cssText = 'width:min(92vw,460px);max-height:85vh;overflow:auto;border-radius:16px;padding:16px;background:#0d1b20;color:#fff;border:1px solid #E3A92B';
  g.innerHTML = '<h2>✏️ Edit post</h2>';
  const inp = {};
  F.forEach(([k, label]) => {
    const l = document.createElement('label'), i = document.createElement(k === 'description' || k === 'extra' ? 'textarea' : 'input');
    l.textContent = label; i.value = all[k] ?? ''; i.style.width = '100%';
    if (k === 'vacancies') { i.type = 'number'; i.min = 1; i.max = 999 }
    inp[k] = i; g.append(l, i);
  });
  const err = document.createElement('p'), ok = document.createElement('button'), no = document.createElement('button');
  err.style.color = '#ff8a8a'; ok.type = no.type = 'button'; ok.textContent = 'Save'; no.textContent = 'Cancel';
  g.append(err, ok, ' ', no); document.body.append(g); g.showModal();
  g.onclose = () => g.remove(); no.onclick = () => g.close();
  ok.onclick = async () => {
    const d = {}; for (const k in inp) d[k] = inp[k].value.trim();
    ok.disabled = true;
    const { error } = await sb.rpc('edit_job_post', { pid: p.id, d });
    ok.disabled = false;
    if (error) { err.textContent = error.message; return }
    g.close(); done();
  };
};
