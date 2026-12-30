/* EU ExamHub - browser app (no framework, no Internet needed)
   Talks to api.ashx. Answers are saved to SQL Server; if the network or the
   database is briefly unavailable (failover), answers wait in this browser and
   are re-sent automatically. */
'use strict';

const $ = (s, el = document) => el.querySelector(s);
const view = $('#view');
const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const L = i => 'ABCDEFGH'[i];
const fmt = iso => iso ? new Date(iso).toLocaleString('en-GB', { dateStyle: 'short', timeStyle: 'short' }) : '–';
const MODE = { E: 'Exam simulation', P: 'Practice', R: 'Review my mistakes' };

const S = { me: null, att: null, answers: {}, fb: {}, idx: 0, offset: 0, pending: {}, timers: [], reviewing: false, autoSubmitted: false };

/* ------------------------------------------------------------------ API */
async function api(action, { body, qs = '' } = {}) {
  let res;
  try {
    res = await fetch('api.ashx?a=' + action + qs, {
      method: body ? 'POST' : 'GET', credentials: 'include',
      headers: { 'X-ExamHub': '1', 'Content-Type': 'application/json' },
      body: body ? JSON.stringify(body) : undefined
    });
  } catch (e) { const err = new Error('Network unreachable'); err.offline = true; throw err; }
  const data = await res.json().catch(() => ({ error: 'Unexpected answer from the server (' + res.status + ')' }));
  const web = res.headers.get('X-Served-By') || data.server;
  if (web) footer(web, data.sql);
  if (!res.ok) { const err = new Error(data.error || res.statusText); err.status = res.status; err.offline = res.status === 503; throw err; }
  return data;
}
function footer(web, sql) {
  if (sql) S.sql = sql;
  $('#srv').textContent = 'Web: ' + web + (S.sql ? '  ·  Database: ' + S.sql : '');
}
function banner(msg, ok) {
  const b = $('#netBanner');
  b.hidden = !msg; b.textContent = msg || ''; b.className = 'banner' + (ok ? ' ok' : '');
}

/* ------------------------------------------------------------------ router */
function clearTimers() { S.timers.forEach(clearInterval); S.timers = []; $('#timer').hidden = true; setProgress(0); }
function setProgress(p) { $('#progBar').style.width = Math.round(p * 100) + '%'; }
function go(hash) { location.hash = hash; }

async function route() {
  clearTimers(); S.reviewing = false;
  const [, page, arg] = (location.hash || '#/home').split('/');
  try {
    if (page === 'attempt') await quiz(arg);
    else if (page === 'result') await result(arg);
    else if (page === 'progress') await progress(decodeURIComponent(arg));
    else if (page === 'admin') await admin();
    else await home();
    window.scrollTo(0, 0);
  } catch (e) { showError(e); }
}
function showError(e) {
  view.innerHTML = `<div class="notice bad"><b>${esc(e.message)}</b></div><p><a class="btn" href="#/home">Back to the exams</a></p>`;
}
window.addEventListener('hashchange', route);

/* ------------------------------------------------------------------ boot */
async function boot() {
  try {
    S.me = await api('me');
    $('#who').textContent = S.me.user;
    $('#adminLink').hidden = !S.me.isAdmin;
    $('#modeBadge').hidden = S.me.mode !== 'EXAM';
    footer(S.me.server, S.me.sql);
    await route();
  } catch (e) { showError(e); }
}

/* ------------------------------------------------------------------ home */
async function home() {
  const data = await api('exams');
  S.me.mode = data.mode; $('#modeBadge').hidden = data.mode !== 'EXAM';
  if (data.mode === 'EXAM') return homeExamMode(data.exams);

  view.innerHTML = `
    <section class="hero">
      <div class="eyebrow">EU Business School · School of Technology</div>
      <h1>Theory exams, fair everywhere.</h1>
      <p>Train in practice mode, simulate the real exam, and review your mistakes. Your progress is saved with your school account (${esc(S.me.user)}), on any PC.</p>
    </section>
    <div class="grid2">${data.exams.map(examPanel).join('')}</div>`;
  view.onclick = async ev => {
    const b = ev.target.closest('[data-act]'); if (!b) return;
    const exam = b.dataset.exam, act = b.dataset.act;
    if (act === 'progress') return go('#/progress/' + encodeURIComponent(exam));
    if (act === 'resume') return go('#/attempt/' + b.dataset.id);
    const domain = act === 'P' ? $(`select[data-exam="${CSS.escape(exam)}"]`).value : '';
    b.disabled = true;
    try { const r = await api('start', { body: { exam, mode: act, domain } }); go('#/attempt/' + r.id); }
    catch (e) { b.disabled = false; alert(e.message); }
  };
}

function examPanel(e) {
  const resume = e.activeAttempt
    ? `<button class="btn primary" data-act="resume" data-id="${esc(e.activeAttempt)}">Resume exam simulation</button>`
    : `<button class="btn primary" data-act="E" data-exam="${esc(e.ExamCode)}">Start exam simulation</button>`;
  return `<section class="panel lead">
    <div class="eyebrow">${esc(e.Vendor)} · ${esc(e.ExamCode)}</div>
    <h2>${esc(e.Title)}</h2>
    <p>${e.QuestionCount} questions · ${e.DurationMin} minutes · pass mark ${e.PassPercent}%</p>
    <div class="row">${resume}</div>
    <div class="row">
      <select data-exam="${esc(e.ExamCode)}" aria-label="Domain for practice">
        <option value="">All domains</option>
        ${e.domains.map(d => `<option value="${esc(d.Domain)}">${esc(d.Domain)} (${d.Questions})</option>`).join('')}
      </select>
      <button class="btn" data-act="P" data-exam="${esc(e.ExamCode)}">Practice</button>
    </div>
    <div class="row">
      <button class="btn" data-act="R" data-exam="${esc(e.ExamCode)}" ${e.mistakes ? '' : 'disabled'}>Review my mistakes (${e.mistakes})</button>
      <button class="btn ghost" data-act="progress" data-exam="${esc(e.ExamCode)}">My progress</button>
    </div>
  </section>`;
}

function homeExamMode(exams) {
  const open = exams.filter(e => e.open);
  view.innerHTML = `
    <section class="hero">
      <div class="eyebrow">Official exam session</div>
      <h1>Choose your exam.</h1>
      <p>Your answers are saved automatically on the school servers. If the connection drops, keep working: nothing is lost. Results are published later by the Exam Office.</p>
    </section>
    ${open.length ? '' : '<div class="notice">No exam is open right now. Please wait for the invigilator.</div>'}
    <div class="grid2">${open.map(e => `
      <section class="panel lead">
        <div class="eyebrow">${esc(e.Vendor)} · ${esc(e.ExamCode)}</div>
        <h2>${esc(e.Title)}</h2>
        <p>${e.QuestionCount} questions · ${e.DurationMin} minutes</p>
        <div class="row">${
          e.officialDone ? '<span class="pill ok">SUBMITTED ✓</span>'
          : e.activeAttempt ? `<button class="btn primary" data-id="${esc(e.activeAttempt)}">Resume my exam</button>`
          : `<button class="btn primary" data-exam="${esc(e.ExamCode)}">Start the official exam</button>`}</div>
      </section>`).join('')}</div>`;
  view.onclick = async ev => {
    const b = ev.target.closest('button'); if (!b) return;
    if (b.dataset.id) return go('#/attempt/' + b.dataset.id);
    if (!confirm('Start the official exam ' + b.dataset.exam + '? The timer starts now and you have one attempt.')) return;
    b.disabled = true;
    try { const r = await api('start', { body: { exam: b.dataset.exam, mode: 'E' } }); go('#/attempt/' + r.id); }
    catch (e) { b.disabled = false; alert(e.message); }
  };
}

/* ------------------------------------------------------------------ quiz */
const pendKey = () => 'examhub-pending-' + S.att.AttemptId;

async function quiz(id) {
  const att = await api('attempt', { qs: '&id=' + encodeURIComponent(id) });
  if (att.SubmittedAt) return go('#/result/' + id);
  S.att = att; S.answers = att.answers || {}; S.fb = {}; S.autoSubmitted = false;
  S.offset = Date.parse(att.now) - Date.now();
  // Answers that could not reach the server last time (crash, network cut) are restored from this browser.
  try { S.pending = JSON.parse(localStorage.getItem(pendKey()) || '{}'); } catch { S.pending = {}; }
  for (const p of Object.values(S.pending)) S.answers[p.q] = { sel: p.sel, flag: p.flag };
  const firstEmpty = att.questions.findIndex(q => !S.answers[q.id]);
  S.idx = firstEmpty < 0 ? 0 : firstEmpty;

  if (att.Mode === 'E' && att.DeadlineAt) {
    $('#timer').hidden = false; tick();
    S.timers.push(setInterval(tick, 1000));
  }
  S.timers.push(setInterval(flush, 30000));   // autosave every 30 seconds (and after each change)
  flush();
  view.onclick = quizClick; view.onchange = quizChange;
  renderQ();
}

function tick() {
  const left = Math.max(0, Date.parse(S.att.DeadlineAt) - (Date.now() + S.offset));
  const m = Math.floor(left / 60000), s = Math.floor(left / 1000) % 60;
  const t = $('#timer'); t.textContent = '⏱ ' + m + ':' + String(s).padStart(2, '0');
  t.classList.toggle('low', left < 5 * 60000);
  if (left === 0 && !S.autoSubmitted) { S.autoSubmitted = true; submitAttempt(true); }
}

function answeredCount() { return S.att.questions.filter(q => (S.answers[q.id]?.sel || []).length).length; }

function renderQ() {
  const a = S.att, q = a.questions[S.idx], ans = S.answers[q.id] || { sel: [], flag: false };
  const exam = a.Mode === 'E', fb = S.fb[q.id], last = S.idx === a.questions.length - 1;
  setProgress(answeredCount() / a.questions.length);
  if (S.reviewing) return renderReview();
  const optClass = i => {
    if (fb) return fb.answer.includes(i) ? 'right' : (ans.sel.includes(i) ? 'wrong' : '');
    return ans.sel.includes(i) ? 'sel' : '';
  };
  view.innerHTML = `
    <div class="qmeta">
      <span class="qnum">Question ${S.idx + 1} <span class="muted">of ${a.questions.length}</span></span>
      <span class="pill acc">${esc(a.ExamCode)}</span>
      <span class="pill neu">${esc(q.domain)}</span>
      <span class="pill ${a.IsOfficial ? 'flag' : 'neu'}">${a.IsOfficial ? 'OFFICIAL EXAM' : esc(MODE[a.Mode])}</span>
      ${q.kind === 'M' ? '<span class="pill flag">Several answers</span>' : ''}
    </div>
    <article class="card">
      <p class="stem">${esc(q.stem)}</p>
      <div class="opts" role="${q.kind === 'M' ? 'group' : 'radiogroup'}">
        ${q.options.map((o, i) => `<label class="opt ${optClass(i)}">
          <input type="${q.kind === 'M' ? 'checkbox' : 'radio'}" name="opt" value="${i}" ${ans.sel.includes(i) ? 'checked' : ''} ${fb ? 'disabled' : ''}>
          <span class="letter">${L(i)}</span><span>${esc(o)}</span></label>`).join('')}
      </div>
      ${fb ? `<div class="ex ${fb.correct ? 'ok' : 'bad'}"><b>${fb.correct ? 'Correct!' : 'Not quite.'}</b> ${esc(fb.explanation)}</div>` : ''}
      <div class="nav">
        <button class="btn" data-nav="prev" ${S.idx === 0 ? 'disabled' : ''}>← Previous</button>
        <span class="row">
          ${exam ? `<button class="btn ${ans.flag ? 'on' : ''}" data-nav="flag">⚑ ${ans.flag ? 'Marked for review' : 'Mark for review'}</button>` : ''}
          ${!exam && !fb ? `<button class="btn primary" data-nav="check" ${ans.sel.length ? '' : 'disabled'}>Check answer</button>` : ''}
          ${last ? `<button class="btn primary" data-nav="finish">${exam ? 'Review & submit' : 'Finish'}</button>`
                 : `<button class="btn ${!exam && !fb ? '' : 'primary'}" data-nav="next">Next →</button>`}
        </span>
      </div>
    </article>
    <section class="panel" style="margin-top:16px">
      <div class="row" style="justify-content:space-between"><b>Questions</b>
        ${exam ? '<button class="btn small" data-nav="finish">Review & submit</button>' : ''}</div>
      <div class="cells">${a.questions.map((x, i) => cell(x, i)).join('')}</div>
      <div class="legend">${exam
        ? '<span><i class="l-done"></i>Answered</span><span><i class="l-flag"></i>Marked for review</span><span><i class="l-new"></i>Not answered</span>'
        : '<span><i class="l-ok"></i>Correct</span><span><i class="l-bad"></i>Wrong</span><span><i class="l-new"></i>Not checked</span>'}</div>
    </section>`;
  view.querySelectorAll('[style]').forEach(el => { const s = el.getAttribute('style'); el.removeAttribute('style'); el.style.cssText = s; });
}

function cell(x, i) {
  const a = S.answers[x.id], fb = S.fb[x.id];
  let cls = fb ? (fb.correct ? 'ok' : 'bad') : ((a?.sel || []).length && S.att.Mode === 'E' ? 'done' : '');
  if (a?.flag) cls += ' flag';
  if (i === S.idx && !S.reviewing) cls += ' cur';
  return `<button class="cell ${cls}" data-goto="${i}" aria-label="Question ${i + 1}">${i + 1}</button>`;
}

function quizChange(ev) {
  if (ev.target.name !== 'opt') return;
  const q = S.att.questions[S.idx];
  const sel = [...view.querySelectorAll('input[name=opt]:checked')].map(x => +x.value);
  const ans = S.answers[q.id] = { sel, flag: S.answers[q.id]?.flag || false };
  if (S.att.Mode === 'E') queueSave(q.id, ans);   // exam: save at once
  renderQ();
}

async function quizClick(ev) {
  const g = ev.target.closest('[data-goto]');
  if (g) { S.reviewing = false; S.idx = +g.dataset.goto; return renderQ(); }
  const b = ev.target.closest('[data-nav]'); if (!b) return;
  const q = S.att.questions[S.idx], n = b.dataset.nav;
  if (n === 'prev') { S.idx--; return renderQ(); }
  if (n === 'next') { S.idx++; return renderQ(); }
  if (n === 'flag') { const a = S.answers[q.id] = S.answers[q.id] || { sel: [], flag: false }; a.flag = !a.flag; queueSave(q.id, a); return renderQ(); }
  if (n === 'check') return checkAnswer(q);
  if (n === 'finish') {
    if (S.att.Mode === 'E') { S.reviewing = true; return renderQ(); }
    return submitAttempt(false);
  }
  if (n === 'back') { S.reviewing = false; return renderQ(); }
  if (n === 'submit') {
    if (b.dataset.armed !== '1') { b.dataset.armed = '1'; b.textContent = 'Click again to confirm'; return; }
    return submitAttempt(false);
  }
}

async function checkAnswer(q) {
  const a = S.answers[q.id];
  try {
    const r = await api('save', { body: { id: S.att.AttemptId, q: q.id, sel: a.sel, flag: false } });
    S.fb[q.id] = r.feedback; banner(''); savedInfo(r);
  } catch (e) { banner(e.offline ? 'Connection lost. Please try "Check answer" again in a moment.' : e.message); }
  renderQ();
}

function renderReview() {
  const a = S.att, empty = a.questions.filter(q => !(S.answers[q.id]?.sel || []).length).length;
  const flagged = a.questions.filter(q => S.answers[q.id]?.flag).length;
  view.innerHTML = `
    <section class="hero"><div class="eyebrow">${esc(a.ExamCode)} · review before submitting</div>
      <h1>Ready to submit?</h1>
      <p>You can still go back to any question. After you submit, answers can no longer be changed.</p></section>
    <div class="stats" style="margin-bottom:16px">
      <div class="stat"><b>${a.questions.length - empty}</b><span>answered</span></div>
      <div class="stat"><b>${empty}</b><span>not answered</span></div>
      <div class="stat"><b>${flagged}</b><span>marked for review</span></div></div>
    ${empty ? `<div class="notice">You have ${empty} unanswered question(s). Unanswered questions count as wrong.</div>` : ''}
    <section class="panel" style="margin-top:16px">
      <div class="cells">${a.questions.map((x, i) => cell(x, i)).join('')}</div>
      <div class="legend"><span><i class="l-done"></i>Answered</span><span><i class="l-flag"></i>Marked for review</span><span><i class="l-new"></i>Not answered</span></div>
      <div class="row"><button class="btn" data-nav="back">← Back to the questions</button>
        <button class="btn primary" data-nav="submit">Submit exam</button></div>
    </section>`;
  view.querySelectorAll('[style]').forEach(el => { const s = el.getAttribute('style'); el.removeAttribute('style'); el.style.cssText = s; });
}

/* ---- saving: queue in the browser, send to SQL, retry until it works */
function queueSave(qid, a) {
  S.pending[qid] = { q: qid, sel: a.sel, flag: !!a.flag };
  localStorage.setItem(pendKey(), JSON.stringify(S.pending));
  clearTimeout(S.saveSoon); S.saveSoon = setTimeout(flush, 300);
}
async function flush() {
  if (!S.att || S.flushing) return;
  S.flushing = true;
  try {
    for (const p of Object.values(S.pending)) {
      try {
        const r = await api('save', { body: { id: S.att.AttemptId, ...p } });
        delete S.pending[p.q]; savedInfo(r); banner('');
      } catch (e) {
        if (e.status === 409) { delete S.pending[p.q]; continue; }   // time up / already submitted
        banner('Connection to the server lost. Keep working: your answers are kept on this PC and sent automatically.');
        setTimeout(flush, 5000);
        break;
      }
    }
    localStorage.setItem(pendKey(), JSON.stringify(S.pending));
  } finally { S.flushing = false; }
}
function savedInfo(r) { $('#saved').textContent = 'Saved ' + new Date(r.savedAt).toLocaleTimeString('en-GB') + ' by ' + r.server; }

async function submitAttempt(auto) {
  await flush();
  if (Object.keys(S.pending).length && !auto) { banner('Some answers are not saved yet. Wait for the connection, then submit again.'); return; }
  try {
    await api('submit', { body: { id: S.att.AttemptId } });
    localStorage.removeItem(pendKey());
    go('#/result/' + S.att.AttemptId);
  } catch (e) { banner('Submit failed: ' + e.message + '. Retrying…'); setTimeout(() => submitAttempt(auto), 5000); }
}

/* ------------------------------------------------------------------ result */
async function result(id) {
  const r = await api('result', { qs: '&id=' + encodeURIComponent(id) });
  view.onclick = null; view.onchange = null;
  if (r.pending) {
    view.innerHTML = `<section class="hero"><div class="eyebrow">${esc(r.exam)} · official exam</div>
      <h1>Exam submitted ✓</h1><p>Your answers are safely stored. The Exam Office will publish the results.</p></section>
      <a class="btn" href="#/home">Back</a>`;
    return;
  }
  const passed = r.score >= r.pass, exam = r.mode === 'E';
  view.innerHTML = `
    <section class="hero"><div class="eyebrow">${esc(r.exam)} · ${r.official ? 'official exam' : esc(MODE[r.mode])}</div>
      <h1>${esc(r.title)}</h1></section>
    <div class="row" style="gap:20px;margin-bottom:10px"><span class="score">${r.score}%</span>
      ${exam ? `<span class="pill ${passed ? 'ok' : 'bad'}">${passed ? 'PASS' : 'FAIL'} · pass mark ${r.pass}%</span>` : ''}</div>
    <div class="sec"><h2>Score by domain</h2></div>
    <div class="panel">${r.domains.map(d => `
      <div><div class="row" style="justify-content:space-between"><span>${esc(d.domain)}</span><span class="mono">${d.correct}/${d.total}</span></div>
      <div class="meter ${d.correct / d.total >= r.pass / 100 ? 'ok' : 'bad'}"><i data-w="${Math.round(100 * d.correct / d.total)}"></i></div></div>`).join('')}</div>
    <div class="sec"><h2>Review</h2><span class="row"><a class="btn" href="#/progress/${encodeURIComponent(r.exam)}">My progress</a><a class="btn" href="#/home">Home</a></span></div>
    <div class="review">${r.review.map((q, n) => `
      <article class="card"><div class="qmeta"><b>Q${n + 1}</b><span class="pill neu">${esc(q.domain)}</span>
        <span class="pill ${q.correct ? 'ok' : 'bad'}">${q.correct ? 'Correct' : q.sel.length ? 'Wrong' : 'Not answered'}</span></div>
        <p class="stem">${esc(q.stem)}</p>
        <div class="opts">${q.options.map((o, i) => `<div class="opt ${q.answer.includes(i) ? 'right' : q.sel.includes(i) ? 'wrong' : ''}">
          <span class="letter">${L(i)}</span><span>${esc(o)}${q.sel.includes(i) ? ' <span class="pill neu">your answer</span>' : ''}</span></div>`).join('')}</div>
        <div class="ex">${esc(q.explanation)}</div></article>`).join('')}</div>`;
  view.querySelectorAll('[data-w]').forEach(i => i.style.width = i.dataset.w + '%');
  view.querySelectorAll('[style]').forEach(el => { const s = el.getAttribute('style'); el.removeAttribute('style'); el.style.cssText = s; });
}

/* ------------------------------------------------------------------ progress */
async function progress(exam) {
  const p = await api('progress', { qs: '&exam=' + encodeURIComponent(exam) });
  view.onclick = null; view.onchange = null;
  const byDomain = {};
  p.cells.forEach((c, i) => (byDomain[c.Domain] = byDomain[c.Domain] || []).push({ ...c, n: i + 1 }));
  const ok = p.cells.filter(c => c.Status === 'ok').length, bad = p.cells.filter(c => c.Status === 'bad').length;
  view.innerHTML = `
    <section class="hero"><div class="eyebrow">${esc(exam)} · my progress</div><h1>Where you stand</h1>
      <p>Each square is one question of the bank, colored by your latest answer.</p></section>
    <div class="stats"><div class="stat"><b>${ok}</b><span>correct</span></div><div class="stat"><b>${bad}</b><span>to review</span></div>
      <div class="stat"><b>${p.cells.length - ok - bad}</b><span>never seen</span></div></div>
    <div class="sec"><h2>By domain</h2><span class="legend"><span><i class="l-ok"></i>Correct</span><span><i class="l-bad"></i>Wrong</span><span><i class="l-new"></i>Not seen</span></span></div>
    <div class="panel">${Object.entries(byDomain).map(([d, cs]) => `
      <div class="dblock"><div class="h"><b>${esc(d)}</b><small class="mono">${cs.filter(c => c.Status === 'ok').length}/${cs.length}</small></div>
      <div class="cells">${cs.map(c => `<span class="cell ${c.Status || ''}" title="Question ${c.n}"></span>`).join('')}</div></div>`).join('')}</div>
    <div class="sec"><h2>History</h2><a class="btn" href="#/home">Home</a></div>
    <div class="panel tablewrap"><table><thead><tr><th>Date</th><th>Mode</th><th>Score</th><th></th></tr></thead><tbody>
      ${p.history.map(h => `<tr><td>${fmt(h.StartedAt)}</td><td>${h.IsOfficial ? 'Official exam' : esc(MODE[h.Mode])}${h.Domain ? ' · ' + esc(h.Domain) : ''}</td>
        <td>${h.ScorePercent == null ? '<span class="pill neu">not published</span>' : h.ScorePercent + '%'}</td>
        <td><a href="#/result/${esc(h.Id)}">View</a></td></tr>`).join('') || '<tr><td colspan="4" class="muted">No attempt yet.</td></tr>'}
    </tbody></table></div>`;
}

/* ------------------------------------------------------------------ admin */
async function admin() {
  const d = await api('admin');
  view.onchange = null;
  const tbl = (head, rows, empty) => `<div class="panel tablewrap"><table><thead><tr>${head.map(h => `<th>${h}</th>`).join('')}</tr></thead>
    <tbody>${rows.join('') || `<tr><td colspan="${head.length}" class="muted">${empty}</td></tr>`}</tbody></table></div>`;
  view.innerHTML = `
    <section class="hero"><div class="eyebrow">Exam Office</div><h1>Admin</h1>
      <p>Switch to <b>Exam mode</b> on exam day: students then only see the exams you open, with one official attempt each. Results stay hidden until you publish them.</p></section>
    <section class="panel lead">
      <div class="row"><span class="eyebrow">Session mode</span>
        <span class="seg" id="modeSeg">
          <button data-mode="TRAINING" aria-pressed="${d.mode === 'TRAINING'}">Training</button>
          <button data-mode="EXAM" aria-pressed="${d.mode === 'EXAM'}">Exam mode</button></span></div>
      <div class="row"><span class="eyebrow">Open in exam mode</span>
        ${d.exams.map(e => `<label class="check"><input type="checkbox" name="open" value="${esc(e.ExamCode)}" ${d.openExams.includes(e.ExamCode) ? 'checked' : ''}>${esc(e.Title)}</label>`).join('')}</div>
      <label class="check"><input type="checkbox" id="pub" ${d.resultsPublished ? 'checked' : ''}>Publish official results to students</label>
      <div class="row"><button class="btn primary" id="saveSettings">Save settings</button><span id="saveMsg" class="muted"></span></div>
    </section>
    <div class="sec"><h2>Exams in progress</h2><span class="muted">refreshes every 10 s</span></div>
    ${tbl(['Student', 'Exam', 'Type', 'Started', 'Ends', 'Answered', 'Last save', 'Saved by'], d.live.map(l => `<tr><td>${esc(l.UserName)}</td><td>${esc(l.ExamCode)}</td>
      <td>${l.IsOfficial ? '<span class="pill flag">official</span>' : 'simulation'}</td><td>${fmt(l.StartedAt)}</td><td>${fmt(l.DeadlineAt)}</td>
      <td>${l.Answered}/${l.Total}</td><td>${fmt(l.LastSave)}</td><td class="mono">${esc(l.LastServer || '–')}</td></tr>`), 'No exam in progress.')}
    <div class="sec"><h2>Official results</h2></div>
    ${tbl(['Student', 'Exam', 'Submitted', 'Score', 'Result'], d.official.map(o => `<tr><td>${esc(o.UserName)}</td><td>${esc(o.ExamCode)}</td><td>${fmt(o.SubmittedAt)}</td>
      <td>${o.ScorePercent}%</td><td><span class="pill ${o.ScorePercent >= o.PassPercent ? 'ok' : 'bad'}">${o.ScorePercent >= o.PassPercent ? 'PASS' : 'FAIL'}</span></td></tr>`), 'No official exam yet.')}
    <div class="sec"><h2>Students (training)</h2></div>
    ${tbl(['Student', 'Exam', 'Attempts', 'Best simulation', 'Accuracy', 'Last activity'], d.students.map(s => `<tr><td>${esc(s.UserName)}</td><td>${esc(s.ExamCode)}</td>
      <td>${s.Attempts}</td><td>${s.BestExam == null ? '–' : s.BestExam + '%'}</td><td>${s.Accuracy == null ? '–' : s.Accuracy + '%'}</td><td>${fmt(s.LastActivity)}</td></tr>`), 'No activity yet.')}
    <div class="sec"><h2>Most-missed questions</h2></div>
    ${tbl(['Exam', 'Domain', 'Question', 'Wrong'], d.missed.map(m => `<tr><td>${esc(m.ExamCode)}</td><td>${esc(m.Domain)}</td><td>${esc(m.Stem)}</td>
      <td>${m.Wrong}/${m.Answers}</td></tr>`), 'No answers yet.')}`;
  let mode = d.mode, dirty = false;
  view.onclick = async ev => {
    if (ev.target.matches('input')) dirty = true;
    const m = ev.target.closest('[data-mode]');
    if (m) dirty = true;
    if (m) { mode = m.dataset.mode; view.querySelectorAll('#modeSeg button').forEach(b => b.setAttribute('aria-pressed', b.dataset.mode === mode)); return; }
    if (ev.target.id !== 'saveSettings') return;
    const openExams = [...view.querySelectorAll('input[name=open]:checked')].map(x => x.value);
    if (mode === 'EXAM' && !openExams.length) { $('#saveMsg').textContent = 'Open at least one exam for exam mode.'; return; }
    try {
      await api('settings', { body: { mode, openExams, resultsPublished: $('#pub').checked } });
      S.me.mode = mode; $('#modeBadge').hidden = mode !== 'EXAM';
      dirty = false;
      $('#saveMsg').textContent = 'Saved ✓ ' + new Date().toLocaleTimeString('en-GB');
    } catch (e) { $('#saveMsg').textContent = e.message; }
  };
  S.timers.push(setInterval(() => { if (location.hash === '#/admin' && !dirty) route(); }, 10000));
}

boot();
