'use strict';

const $ = id => document.getElementById(id);
const modes = new Map([['local', 'Local'], ['test', 'Test'], ['production', 'Production']]);
const statuses = document.querySelectorAll('[data-status]');
const pageSize = 25;
const count = n => n.toLocaleString('vi-VN');
const visible = active => active ? 'Đang hiện' : 'Đã ẩn';
const fold = text => text.toLowerCase().normalize('NFD').replace(/\p{M}/gu, '').replaceAll('đ', 'd');
const searchKey = m => fold(`${m.sheetId} ${m.title || ''} ${m.artist || ''}`);
const difficulty = m => m?.difficulty.toLowerCase().replace(/[:_ -]/g, '') || 'unknown';
const label = d => d === 'remaster' ? 'Re:MASTER' : d === 'unknown' ? 'Không rõ' : d.toUpperCase();
const description = m => m ? `${m.title || 'Không tên'} · ${m.artist || '—'} · ${m.type.toUpperCase()} · ${label(difficulty(m))} ${m.level || ''}` : 'Chưa có thông tin bài hát';
let session, library, original, baseline;
let page = 1, statusFilter = 'all', ready = false, writing = false;
let detailRequest, pending, reloadRequired = false;

function node(tag, text, className) {
  const el = document.createElement(tag);
  if (text != null) el.textContent = text;
  if (className) el.className = className;
  return el;
}

function icon(name) {
  const ns = 'http://www.w3.org/2000/svg';
  const svg = document.createElementNS(ns, 'svg');
  const use = document.createElementNS(ns, 'use');
  use.setAttribute('href', `#${name}`);
  svg.setAttribute('aria-hidden', 'true');
  svg.append(use);
  return svg;
}

async function api(path, method = 'GET', body, confirmation) {
  const headers = {};
  if (body) {
    headers['Content-Type'] = 'application/json';
    headers['X-CSRF-Token'] = session.csrfToken;
    if (confirmation) headers['X-Production-Confirmation'] = confirmation;
  }
  const res = await fetch(`/api/${path}`, {
    method, headers, body: JSON.stringify(body), mode: 'same-origin', redirect: 'error', cache: 'no-store',
  });
  const data = await res.json();
  if (!res.ok) throw Object.assign(new Error(data.error.message), { status: res.status, code: data.error.code });
  return data;
}

function message(err) {
  switch (err.code) {
    case 'compiler_rejected': return 'Trình biên dịch từ chối chart. Kiểm tra cú pháp Simai, nhịp và thời gian.';
    case 'compiler_unavailable': return 'Không chạy được Dart. Kiểm tra PREVIEW_DART và chạy flutter pub get trong mobile/.';
    case 'invalid_simai': return 'Kiểm tra phân nhịp {…}, ký tự điều khiển và dấu kết thúc ,E.';
    case 'invalid_bpm': return 'BPM phải dương và khớp với đầu Simai.';
  }
  if (err.status === 403) return 'Phiên hoặc xác nhận không hợp lệ. Sao chép bản nháp rồi tải lại trang.';
  if (err.status === 409) return 'Dữ liệu đã thay đổi. Sao chép bản nháp rồi tải lại để đối chiếu.';
  return err.status ? `${err.code}: ${err.message}` : 'Không đọc được phản hồi. Kiểm tra máy chủ và tải lại.';
}

function renderRow(record) {
  const { metadata: m, sheetId, active } = record;
  const tr = node('tr');
  const song = node('td');
  const open = node('button');
  const title = node('span');
  title.append(node('strong', m?.title || sheetId), node('small', m?.artist || '—'));
  open.append(icon('disc'), title);
  open.title = `${description(m)} · ${sheetId}`;
  open.setAttribute('aria-label', `Mở ${open.title}`);
  open.disabled = !ready;
  open.onclick = () => openEditor(record);
  song.append(open);
  const diff = difficulty(m);
  tr.dataset.diff = diff;
  const badge = node('td');
  badge.append(node('span', label(diff), 'badge'), node('b', m?.level || ''));
  const state = node('td');
  state.append(node('span', visible(active), active ? 'live' : 'off'));
  const arrow = node('td');
  arrow.append(icon('next'));
  tr.append(song, node('td', sheetId), node('td', m?.type.toUpperCase() || '—'), badge,
    node('td', record.initialBpm), node('td', record.offsetMs), state, arrow);
  tr.onclick = e => {
    if (!e.target.closest('button') && !getSelection().toString()) open.click();
  };
  return tr;
}

function render() {
  if (!library) return;
  const q = fold($('query').value.trim());
  const records = library.records.filter(r => r.key.includes(q) &&
    (!$('type').value || r.metadata?.type === $('type').value) &&
    (!$('difficulty').value || difficulty(r.metadata) === $('difficulty').value));
  const totals = { all: records.length, active: records.filter(r => r.active).length };
  totals.hidden = totals.all - totals.active;
  for (const button of statuses) {
    button.setAttribute('aria-pressed', button.dataset.status === statusFilter);
    button.querySelector('b').textContent = count(totals[button.dataset.status]);
  }
  const filtered = records.filter(r => statusFilter === 'all' || r.active === (statusFilter === 'active'));
  const pages = Math.max(1, Math.ceil(filtered.length / pageSize));
  page = Math.min(page, pages);
  const start = (page - 1) * pageSize;
  const slice = filtered.slice(start, start + pageSize);
  $('rows').replaceChildren(...slice.map(renderRow));
  $('empty').hidden = !!filtered.length;
  $('empty').textContent = library.records.length ? 'Không tìm thấy chart. Thử đặt lại bộ lọc.' : 'Thư viện trống. Chọn “Thêm chart” để bắt đầu.';
  $('range').textContent = filtered.length ? `${count(start + 1)}–${count(start + slice.length)} / ${count(filtered.length)} chart` : '0 chart';
  $('page').replaceChildren(...Array.from({ length: pages }, (_, i) => new Option(`${i + 1} / ${pages}`, i + 1)));
  $('page').value = page;
  $('page').disabled = pages === 1;
  $('prev').disabled = page === 1;
  $('forward').disabled = page === pages;
}

function resetPage() { page = 1; render(); }
function clearFilters() {
  statusFilter = 'all';
  for (const id of ['query', 'type', 'difficulty']) $(id).value = '';
  resetPage();
}
for (const button of statuses) button.onclick = () => { statusFilter = button.dataset.status; resetPage(); };
for (const id of ['query', 'type', 'difficulty']) $(id).oninput = resetPage;
$('clear').onclick = clearFilters;
function goToPage(number) {
  page = number;
  render();
  $('rows').querySelector('button:enabled')?.focus({ preventScroll: true });
  $('query').scrollIntoView({ block: 'start' });
}
$('prev').onclick = () => goToPage(page - 1);
$('forward').onclick = () => goToPage(page + 1);
$('page').onchange = () => goToPage(Number($('page').value));
$('environment').onclick = () => $('help').showModal();
$('reload').onclick = () => load();
$('add').onclick = () => openEditor(null);

async function load(success = '') {
  ready = false;
  $('reload').disabled = $('add').disabled = true;
  $('notice').textContent = 'Đang tải thư viện…';
  $('problem').textContent = '';
  render();
  try {
    const next = await api('session');
    if (!modes.has(next.mode) || !next.target || !next.csrfToken) throw new Error();
    if (session && (session.mode !== next.mode || session.target !== next.target)) {
      library = null;
      $('rows').replaceChildren();
      location.reload();
      return;
    }
    session = next;
    document.body.dataset.mode = session.mode;
    $('mode').textContent = modes.get(session.mode);
    $('port').textContent = `:${location.port}`;
    $('current').textContent = `${$('mode').textContent} · ${location.host} · ${session.target}`;
    $('production').hidden = session.mode !== 'production';
    $('production').textContent = `Production · Ghi trực tiếp vào ${session.target}`;
    const data = await api('charts');
    for (const r of data.records) r.key = searchKey(r.metadata || r);
    for (const m of data.unassigned) m.key = searchKey(m);
    library = data;
    const selected = $('difficulty').value;
    const diffs = new Set(data.records.map(r => difficulty(r.metadata)));
    $('difficulty').replaceChildren(new Option('Mọi độ khó', ''), ...Array.from(diffs, d => new Option(label(d), d)));
    if (diffs.has(selected)) $('difficulty').value = selected;
    $('source').textContent = data.catalogSource === 'unavailable' ? 'Thiếu danh mục · Nhập ID thủ công' :
      `${count(data.unassigned.length)} sheet chưa gán · ${data.catalogSource === 'cache' ? 'Bộ nhớ đệm' : 'Danh mục công khai'}`;
    ready = true;
    $('notice').textContent = success;
  } catch (err) {
    $('notice').textContent = success;
    $('problem').textContent = `${library ? 'Dữ liệu cũ, đã khóa chỉnh sửa. ' : ''}${message(err)} Chọn Tải lại.`;
  } finally {
    $('reload').disabled = false;
    $('add').disabled = !ready;
    render();
  }
}

function choices() {
  const q = fold($('find').value.trim());
  const list = library.unassigned.filter(m => m.key.includes(q));
  $('matches').textContent = library.catalogSource === 'unavailable' ? 'Thiếu danh mục. Nhập ID thủ công.' :
    `${Math.min(10, list.length)} / ${count(list.length)} kết quả · Có thể nhập ID thủ công`;
  $('choices').replaceChildren(...list.slice(0, 10).map(m => {
    const button = node('button', description(m));
    button.type = 'button';
    button.append(node('code', m.sheetId));
    button.onclick = () => {
      $('sheet').value = m.sheetId;
      updateForm();
      $('simai').focus();
    };
    return button;
  }));
}

const snapshot = () => JSON.stringify(['sheet', 'simai', 'bpm', 'offset'].map(id => $(id).value));
const dirty = () => $('editor').open && !$('edit').hidden && baseline !== snapshot();
const opening = () => Number(/^\(\s*([+-]?(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?)\s*\)/i.exec(
  $('simai').value.replace(/\|\|.*/g, '').trimStart())?.[1]);

function updateForm() {
  const id = $('sheet').value;
  const assigned = !original && library.records.some(r => r.sheetId === id);
  $('sheet').setCustomValidity(assigned ? 'Sheet đã có chart, kể cả chart đã ẩn.' : '');
  const m = original ? original.metadata : library.unassigned.find(item => item.sheetId === id);
  $('identity').textContent = original ? `${description(m)} · ${id} · ${visible(original.active)} · ${new Date(original.updatedAt).toLocaleString('vi-VN')}` :
    assigned ? 'Sheet đã có chart. Tìm trong thư viện để sửa hoặc khôi phục.' : id ? description(m) : '';
  const bytes = new TextEncoder().encode($('simai').value).length;
  $('size').textContent = `${count(bytes)} / 40.960 byte`;
  $('simai').setCustomValidity(bytes > 40960 ? 'Simai vượt quá 40 KiB.' : '');
  const bpm = opening();
  $('detect').disabled = !(bpm > 0 && Number.isFinite(bpm));
  $('detect').textContent = $('detect').disabled ? 'Lấy từ Simai' : `Dùng ${bpm} BPM`;
  $('bpm').setCustomValidity(bpm > 0 && bpm === $('bpm').valueAsNumber ? '' : 'BPM phải dương và khớp với đầu Simai.');
  $('offset').setCustomValidity(Number.isSafeInteger($('offset').valueAsNumber) ? '' : 'Nhập số nguyên mili giây.');
  $('save').disabled = reloadRequired || writing || (!!original && !dirty());
  $('visibility').disabled = reloadRequired || writing || dirty();
  $('visibility').title = dirty() ? 'Lưu hoặc bỏ thay đổi trước khi đổi trạng thái.' : '';
}

function feedback(text, retry = false) {
  $('feedback').textContent = text;
  $('retry').hidden = !retry;
  if (text) $('editor').scrollTop = 0;
}

async function openEditor(record) {
  if (!ready) return;
  original = null;
  reloadRequired = false;
  $('edit').hidden = true;
  $('editorTitle').textContent = record ? 'Chi tiết chart' : 'Thêm chart';
  $('destination').textContent = `${modes.get(session.mode)} · ${session.target}`;
  feedback(record ? 'Đang tải Simai…' : '');
  $('editor').showModal();
  $('editor').scrollTop = 0;
  if (record) {
    const request = detailRequest = {};
    try {
      const data = await api(`charts/${encodeURIComponent(record.sheetId)}`);
      if (request !== detailRequest) return;
      original = data.record;
      feedback(record.version !== original.version ? 'Danh sách đã cũ. Đang hiển thị phiên bản mới nhất.' : '');
    } catch (err) {
      if (request === detailRequest) {
        reloadRequired = true;
        feedback(message(err), true);
      }
      return;
    }
  }
  $('picker').hidden = $('sheet').disabled = !!original;
  $('visibility').hidden = !original;
  $('find').value = '';
  if (!original) choices();
  $('sheet').value = original?.sheetId || '';
  $('simai').value = original?.simai || '';
  $('bpm').value = original?.initialBpm ?? '';
  $('offset').value = original?.offsetMs ?? 0;
  $('visibility').textContent = original?.active ? 'Ẩn chart' : 'Khôi phục';
  $('save').textContent = session.mode === 'production' ? 'Xem lại thay đổi' : original ? 'Lưu thay đổi' : 'Tạo chart';
  baseline = snapshot();
  $('edit').hidden = false;
  updateForm();
  $(original ? 'simai' : 'find').focus({ preventScroll: true });
}

function dismiss() {
  if (writing || (dirty() && !confirm('Bỏ thay đổi chưa lưu?'))) return;
  detailRequest = null;
  $('editor').close();
  if (reloadRequired) load();
}
$('dismiss').onclick = $('retry').onclick = dismiss;
$('editor').oncancel = e => { e.preventDefault(); dismiss(); };
$('find').oninput = choices;
$('find').onkeydown = e => { if (e.key === 'Enter') e.preventDefault(); };
$('edit').oninput = () => { if (!reloadRequired) feedback(''); updateForm(); };
$('detect').onclick = () => { $('bpm').value = opening(); updateForm(); };
for (const button of document.querySelectorAll('[data-step]')) button.onclick = () => {
  const step = Number(button.dataset.step);
  $('offset').value = step ? Number($('offset').value) + step : 0;
  updateForm();
};

const actions = { create: 'Tạo chart', update: 'Lưu thay đổi', hide: 'Ẩn chart', restore: 'Khôi phục' };
$('edit').onsubmit = e => {
  e.preventDefault();
  if ($('save').disabled) return;
  review(original ? 'update' : 'create', {
    ...(original ? { version: original.version } : { sheetId: $('sheet').value }),
    simai: $('simai').value, initialBpm: $('bpm').valueAsNumber, offsetMs: $('offset').valueAsNumber,
  });
};
$('visibility').onclick = () => review(original.active ? 'hide' : 'restore', { version: original.version });

function review(operation, body) {
  const sheetId = $('sheet').value;
  const action = { operation, sheetId, body };
  const production = session.mode === 'production';
  if (!production && 'simai' in body) return write(action);
  pending = action;
  $('reviewTitle').textContent = `${actions[operation]} · ${modes.get(session.mode)}`;
  const changes = $('changes');
  changes.replaceChildren(node('p', session.target, 'warning'), node('code', sheetId), node('p', $('identity').textContent));
  const active = operation === 'update' ? original.active : operation !== 'hide';
  changes.append(node('p', `Trạng thái: ${original ? visible(original.active) : 'Chưa tạo'} → ${visible(active)}`));
  if ('simai' in body) {
    changes.append(node('p', `BPM: ${original?.initialBpm ?? '—'} → ${body.initialBpm} · Offset: ${original?.offsetMs ?? '—'} → ${body.offsetMs} ms`));
    if (original) changes.append(node('strong', 'Simai hiện tại'), node('pre', original.simai));
    changes.append(node('strong', 'Simai gửi đi'), node('pre', body.simai), node('small', 'Máy chủ bỏ chú thích || và khoảng trắng thừa khi lưu.'));
  } else {
    changes.append(node('p', active ? 'Kiểm tra lại và hiển thị chart. Không đổi nội dung.' : 'Chart sẽ ngừng hiển thị. Dữ liệu vẫn được giữ để khôi phục.'));
  }
  if (production) {
    const exact = node('details');
    exact.append(node('summary', 'Yêu cầu chính xác (JSON)'), node('pre', JSON.stringify(action, null, 2)));
    changes.append(exact);
  }
  $('approve').textContent = production ? 'Xác nhận ghi Production' : actions[operation];
  $('review').showModal();
  $('review').scrollTop = 0;
}
$('back').onclick = () => $('review').close();
$('review').onclose = () => { pending = null; };
$('approve').onclick = () => {
  const action = pending;
  $('review').close();
  if (action) write(action);
};

async function write(action) {
  if (writing || reloadRequired) return;
  writing = true;
  $('edit').inert = $('dismiss').disabled = true;
  feedback('Đang xử lý… Không đóng trang.');
  const { operation, sheetId, body } = action;
  let sent = false;
  try {
    let token;
    if (session.mode === 'production') {
      const grant = await api('confirm', 'POST', action);
      if (!grant.confirmationToken || grant.target !== session.target || !(grant.expiresAt > Date.now())) {
        throw Object.assign(new Error(), { status: 403 });
      }
      token = grant.confirmationToken;
    }
    const suffix = operation === 'create' ? '' : `/${sheetId}` + (operation === 'update' ? '' : `/${operation}`);
    sent = true;
    await api(`charts${suffix}`, operation === 'update' ? 'PUT' : 'POST', body, token);
    $('editor').close();
    load(`${actions[operation]} thành công · ${sheetId}`);
  } catch (err) {
    const uncertain = sent && (!err.status || err.status >= 500) && err.code !== 'compiler_unavailable';
    reloadRequired = uncertain || [403, 404, 409].includes(err.status);
    feedback(uncertain ? `Chưa rõ kết quả ghi ${sheetId}. Sao chép bản nháp, tải lại và mở chart để kiểm tra trước khi tiếp tục.` : message(err), reloadRequired);
  } finally {
    writing = false;
    $('edit').inert = $('dismiss').disabled = false;
    updateForm();
  }
}

window.addEventListener('beforeunload', e => {
  if (writing || dirty()) { e.preventDefault(); e.returnValue = true; }
});
document.addEventListener('keydown', e => {
  if (e.key === '/' && !document.querySelector('dialog[open]') && e.target !== $('query') && !e.ctrlKey && !e.metaKey) {
    e.preventDefault();
    $('query').focus();
  }
});
load();