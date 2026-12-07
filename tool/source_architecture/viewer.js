// 提供全源码架构图的本地搜索、平移缩放、关系筛选、文件定义和主调度链浏览。
'use strict';
const DATA = JSON.parse(document.getElementById('architecture-data').textContent);
const downloads = JSON.parse(document.getElementById('architecture-downloads').textContent);
for (const link of document.querySelectorAll('[data-download]')) {
  link.addEventListener('click', () => {
    if (link.href.startsWith('blob:')) return;
    const file = downloads[link.dataset.download];
    const bytes = Uint8Array.from(atob(file.base64), character => character.charCodeAt(0));
    link.href = URL.createObjectURL(new Blob([bytes], {type: file.mime}));
  });
}
const byId = new Map(DATA.nodes.map(n => [n.id, n]));
const byKey = new Map(DATA.nodes.map(n => [n.key, n]));
const outgoing = new Map(), incoming = new Map();
for (const edge of DATA.edges) {
  if (!outgoing.has(edge.source)) outgoing.set(edge.source, []);
  if (!incoming.has(edge.target)) incoming.set(edge.target, []);
  outgoing.get(edge.source).push(edge); incoming.get(edge.target).push(edge);
}
const root = document.getElementById('canvas');
const svg = root.querySelector('svg');
const edgeLayer = svg.querySelector('#relations');
const detail = document.getElementById('details');
const search = document.getElementById('search');
const filter = document.getElementById('group-filter');
const mode = document.getElementById('edge-mode');
const list = document.getElementById('file-list');
const tooltip = document.getElementById('hint');
const escapeHtml = s => String(s ?? '').replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const labels = {import:'导入',export:'导出',part:'库分片','part-of':'所属库','conditional-import':'条件导入',call:'静态调用',construct:'构造',callback:'函数引用',inherit:'继承/实现',type:'类型引用',reference:'符号引用',channel:'平台通道',event:'事件/回调',generated:'生成产物',binding:'装配绑定',asset:'资源加载',literal:'文件路径引用'};
let selected = null, activeFlow = null;
let box = {x:0,y:0,w:DATA.width,h:DATA.height};
const nodeEls = new Map([...svg.querySelectorAll('.file-node')].map(e => [e.dataset.key,e]));
const scopePaths = () => DATA.nodes.filter(n => (!filter.value || n.group === filter.value) && (!search.value.trim() || `${n.path} ${n.purpose} ${n.declarations.map(d=>d.qualified).join(' ')}`.toLowerCase().includes(search.value.trim().toLowerCase())));
function setBox(next) {
  box = next;
  svg.setAttribute('viewBox', `${box.x} ${box.y} ${box.w} ${box.h}`);
  const percent = Math.round(root.clientWidth / box.w * 100);
  document.getElementById('zoom-level').value = `${percent}%`;
}
function fitBounds(rect) {
  const ratio = Math.max(root.clientWidth,1)/Math.max(root.clientHeight,1);
  const margin = 48;
  let w = rect.w + margin*2, h = rect.h+margin*2;
  if (w/h < ratio) w = h*ratio; else h = w/ratio;
  setBox({x:rect.x+rect.w/2-w/2,y:rect.y+rect.h/2-h/2,w,h});
}
function focusNode(n) { fitBounds({x:n.x-90,y:n.y-140,w:n.w+180,h:n.h+280}); }
function fitAll() { fitBounds({x:0,y:0,w:DATA.width,h:DATA.height}); }
function zoom(factor, px=root.clientWidth/2, py=root.clientHeight/2) {
  const scale = Math.max(.025, Math.min(24, root.clientWidth / (box.w*factor)));
  const width = root.clientWidth/scale, height = width * root.clientHeight/root.clientWidth;
  const fx=px/root.clientWidth, fy=py/root.clientHeight;
  setBox({x:box.x+box.w*fx-width*fx,y:box.y+box.h*fy-height*fy,w:width,h:height});
}
function activeEdges() {
  const all = mode.value === 'all';
  const primary = new Set(['call','construct','callback','inherit','channel','event','generated','binding','asset']);
  let edges = DATA.edges.filter(e => all || e.kinds.some(k=>primary.has(k)));
  if (mode.value === 'none') return [];
  if (activeFlow) {
    const ids = new Set(activeFlow.paths);
    return edges.filter(e=>ids.has(e.source)&&ids.has(e.target));
  }
  if (selected) return edges.filter(e=>e.source===selected||e.target===selected);
  if (mode.value === 'all') return edges;
  if (filter.value) {
    const ids = new Set(DATA.nodes.filter(n=>n.group===filter.value).map(n=>n.id));
    return edges.filter(e=>ids.has(e.source)&&ids.has(e.target));
  }
  return DATA.edges.filter(e=>e.kinds.some(k=>['channel','binding','generated'].includes(k)));
}
function drawEdges() {
  const edges = activeEdges();
  const connected = new Set(selected ? [selected] : []);
  for (const edge of edges) { connected.add(edge.source); connected.add(edge.target); }
  for (const n of DATA.nodes) {
    const el=nodeEls.get(n.key);
    el.classList.toggle('selected',selected===n.id);
    el.classList.toggle('neighbor',selected!==n.id&&connected.has(n.id));
    el.classList.toggle('dim',!!(selected||activeFlow)&&!connected.has(n.id));
  }
  edgeLayer.innerHTML = edges.map(e=>{
    const a=byId.get(e.source),b=byId.get(e.target);
    if (!a || !b) return '';
    let x1=a.x+a.w, y1=a.y+a.h/2, x2=b.x, y2=b.y+b.h/2;
    if (b.x<a.x) {x1=a.x;x2=b.x+b.w;}
    if (Math.abs(b.x-a.x)<20) {x1=a.x+a.w-12;x2=b.x+b.w-12;y1=a.y+(b.y>a.y?a.h:0);y2=b.y+(b.y>a.y?0:b.h);}
    const dx=Math.max(60,Math.abs(x2-x1)*.42);
    const d=Math.abs(b.x-a.x)<20?`M${x1} ${y1} C${x1+90} ${y1},${x2+90} ${y2},${x2} ${y2}`:`M${x1} ${y1} C${x1+(x2>x1?dx:-dx)} ${y1},${x2+(x2>x1?-dx:dx)} ${y2},${x2} ${y2}`;
    const kind=e.kinds.includes('channel')?'channel':e.kinds.includes('inherit')?'inherit':e.kinds.includes('part')?'part':'';
    return `<path class="edge ${kind} ${selected||activeFlow?'active':''}" d="${d}" marker-end="url(#arrow)"><title>${escapeHtml(a.path+' → '+b.path+' / '+e.kinds.map(k=>labels[k]||k).join('、'))}</title></path>`;
  }).join('');
  document.getElementById('edge-count').textContent = `当前显示 ${edges.length.toLocaleString()} 条文件关系`;
}
function fileButton(n, selectedClass='') { return `<button class="file-hit ${selectedClass}" data-file="${escapeHtml(n.id)}">${escapeHtml(n.name)}<small>${escapeHtml(n.directory)}</small></button>`; }
function renderList() {
  const nodes=scopePaths();
  document.getElementById('match-count').textContent=`${nodes.length.toLocaleString()} / ${DATA.nodes.length.toLocaleString()} 个文件`;
  const grouped=new Map();
  for(const n of nodes){if(!grouped.has(n.group))grouped.set(n.group,[]);grouped.get(n.group).push(n);}
  list.innerHTML=[...grouped.entries()].map(([g,ns])=>`<div class="group-title">${escapeHtml(g)} <span class="count">${ns.length}</span></div>${ns.map(n=>fileButton(n,selected===n.id?'selected':'')).join('')}`).join('');
  renderTable(nodes);
}
function relationHTML(edge,direction) {
  const id=direction==='out'?edge.target:edge.source;
  const n=byId.get(id);
  if(!n)return '';
  const evidence=edge.evidence.map(e=>`${e.line?'L'+e.line+' · ':''}${labels[e.kind]||e.kind} ${e.symbol||e.label||''}${e.count>1?' ×'+e.count:''}`).join('\n');
  return `<div class="relation"><button data-file="${escapeHtml(id)}">${escapeHtml(n.name)}</button><small>${escapeHtml(id)}</small><small>${escapeHtml(edge.kinds.map(k=>labels[k]||k).join(' / '))}</small><details><summary>展开源码依据（${edge.evidence.length}）</summary><div class="path" style="white-space:pre-wrap">${escapeHtml(evidence)}</div></details></div>`;
}
function selectFile(id, focus=true) {
  const n=byId.get(id); if(!n)return;
  selected=id; activeFlow=null;
  const outs=outgoing.get(id)||[], ins=incoming.get(id)||[];
  detail.innerHTML=`<h2>${escapeHtml(n.name)}</h2><div class="path">${escapeHtml(n.path)}</div><div class="chips"><span class="chip">${escapeHtml(n.language)}</span><span class="chip">${n.isArtifact?n.bytes.toLocaleString()+' 字节':n.lines.toLocaleString()+' 行'}</span><span class="chip">${n.declarations.length} 个声明</span>${n.generated?'<span class="chip">'+(n.isArtifact?'生成工件':'生成代码')+'</span>':''}${n.vendor?'<span class="chip">随包第三方源码</span>':''}</div><p>${escapeHtml(n.purpose)}</p><a class="download" href="../../${encodeURI(n.path)}" target="_blank" rel="noopener">打开文件</a><h3>声明与定义</h3>${n.declarations.length?`<details open><summary>全部 ${n.declarations.length} 个声明</summary>${n.declarations.map(d=>`<div class="decl"><b>L${d.line}</b> ${escapeHtml(d.signature||d.qualified)}<br><span>${escapeHtml(d.kind)}${d.doc?' · '+escapeHtml(d.doc):''}</span></div>`).join('')}</details>`:'<p class="empty">'+(n.vendor?'第三方库保留文件级节点，压缩内部符号不作为应用接口展开。':'此文件没有可提取的具名声明。')+'</p>'}<h3>调用 / 引用其他文件（${outs.length}）</h3>${outs.map(e=>relationHTML(e,'out')).join('')||'<p class="empty">没有项目内跨文件关系。</p>'}<h3>被哪些文件调用 / 引用（${ins.length}）</h3>${ins.map(e=>relationHTML(e,'in')).join('')||'<p class="empty">没有项目内入向关系。</p>'}${n.external?.length?`<details><summary>外部依赖（${n.external.length}）</summary><div class="path">${n.external.map(escapeHtml).join('<br>')}</div></details>`:''}`;
  tooltip.textContent=`${n.path} · 已高亮相邻文件，方向为“调用/引用方 → 目标定义文件”`;
  if(focus)focusNode(n);
  drawEdges();renderList();
  const row=list.querySelector('.selected');if(row)row.scrollIntoView({block:'nearest'});
}
function overviewDetails() {
  detail.innerHTML=`<h2>从文件到调度关系</h2><p>图上每个矩形对应一个源码文件或预装 TPG 工件。按真实目录分组，文件内显示职责与主要声明。点击文件可展开全部定义、调用方、被调用方及源码行号。</p><div class="chips"><span class="chip">${DATA.nodes.length.toLocaleString()} 个文件</span><span class="chip">${DATA.edges.length.toLocaleString()} 对文件关系</span><span class="chip">${DATA.declarationCount.toLocaleString()} 个声明</span></div><h3>主要调度链</h3>${DATA.flows.map((f,i)=>`<button class="flow-button" data-flow="${i}">${escapeHtml(f.name)}</button>`).join('')}<h3>读取方式</h3><p>滚轮缩放，拖动画布平移。左侧按文件名、路径、职责或符号检索，目录筛选可直接跳到对应模块。全图始终保留每一个文件节点。</p><div class="legend"><span><i></i>静态调用 / 构造</span><span><i class="dashed"></i>继承 / 实现</span><span><i class="dotted"></i>通道 / 回调</span></div><h3>提取依据</h3><p>Dart 使用 analyzer 解析声明和静态目标。Kotlin/Java 使用唯一类型名匹配，标为符号引用。插件 ESM 导入、manifest 入口与依赖、TPG 实际成员由生成器提取。跨语言通道和动态装配使用核对过的源码锚点。接口调用箭头指向接口声明，实际实现由装配关系补充。</p><p>导入关系来自模块声明，函数引用表示可传递或注册的函数。调用计数记录源码出现次数，具体调度由主要调度链说明。</p><p>实线边框为自有源码，长虚线为生成源码，点线为随包第三方脚本。无依赖的文件也保留在图中。</p><details><summary>范围与快照</summary><p>${escapeHtml(DATA.scope)}</p><p>${escapeHtml(DATA.snapshot)}</p></details>`;
}
function showFlow(index) {
  const flow=DATA.flows[index];if(!flow)return;
  selected=null;activeFlow=flow;
  const ns=flow.paths.map(id=>byId.get(id)).filter(Boolean);
  detail.innerHTML=`<h2>${escapeHtml(flow.name)}</h2><p>${escapeHtml(flow.description)}</p>${flow.paths.map((id,i)=>`<div class="flow-step"><b>${i+1}</b><button data-file="${escapeHtml(id)}">${escapeHtml(id)}</button></div>`).join('')}<p>步骤按这条调度路径排列，点击文件查看完整定义与其他依赖。</p><button id="return-overview">返回总览说明</button>`;
  if(ns.length){const x=Math.min(...ns.map(n=>n.x)),y=Math.min(...ns.map(n=>n.y));fitBounds({x,y,w:Math.max(...ns.map(n=>n.x+n.w))-x,h:Math.max(...ns.map(n=>n.y+n.h))-y});}
  tooltip.textContent=flow.name;drawEdges();
}
function renderTable(nodes) {
  document.getElementById('table-body').innerHTML=nodes.map(n=>`<tr><td><button data-file="${escapeHtml(n.id)}">${escapeHtml(n.path)}</button></td><td>${escapeHtml(n.purpose)}</td><td>${escapeHtml(n.language)}</td><td>${n.declarations.length}</td></tr>`).join('');
}
function resetSelection(){selected=null;activeFlow=null;overviewDetails();drawEdges();renderList();tooltip.textContent='每个矩形代表一个源码或工件文件 · 点击查看定义和调用 · 滚轮缩放 / 拖动平移';}
for(const group of DATA.groups){const o=document.createElement('option');o.value=group.name;o.textContent=`${group.name} (${group.count})`;filter.append(o);}
search.addEventListener('input',renderList);
search.addEventListener('keydown',e=>{if(e.key==='Enter'){const n=scopePaths()[0];if(n)selectFile(n.id);}});
filter.addEventListener('change',()=>{resetSelection();const g=DATA.groups.find(x=>x.name===filter.value);if(g)fitBounds(g);else fitAll();});
mode.addEventListener('change',drawEdges);
document.addEventListener('click',e=>{
  const file=e.target.closest('[data-file]');if(file){selectFile(file.dataset.file);document.getElementById('table-view').classList.remove('open');return;}
  const flow=e.target.closest('[data-flow]');if(flow){showFlow(+flow.dataset.flow);return;}
  if(e.target.closest('#return-overview'))resetSelection();
});
svg.addEventListener('click',e=>{const n=e.target.closest('.file-node');if(n&&!drag.moved)selectFile(byKey.get(n.dataset.key).id,false);});
svg.addEventListener('keydown',e=>{const n=e.target.closest('.file-node');if(n&&(e.key==='Enter'||e.key===' ')){e.preventDefault();selectFile(byKey.get(n.dataset.key).id,false);}});
root.addEventListener('wheel',e=>{e.preventDefault();const r=root.getBoundingClientRect();zoom(e.deltaY>0?1.15:1/1.15,e.clientX-r.left,e.clientY-r.top);},{passive:false});
let drag={down:false,moved:false};
root.addEventListener('pointerdown',e=>{if(e.button!==0)return;drag={down:true,moved:false,x:e.clientX,y:e.clientY,box:{...box}};});
window.addEventListener('pointermove',e=>{if(!drag.down)return;const dx=e.clientX-drag.x,dy=e.clientY-drag.y;if(Math.abs(dx)+Math.abs(dy)>5)drag.moved=true;if(drag.moved){root.classList.add('dragging');setBox({...drag.box,x:drag.box.x-dx*drag.box.w/root.clientWidth,y:drag.box.y-dy*drag.box.h/root.clientHeight});}});
window.addEventListener('pointerup',()=>{drag.down=false;root.classList.remove('dragging');});
document.getElementById('zoom-in').onclick=()=>zoom(1/1.3);
document.getElementById('zoom-out').onclick=()=>zoom(1.3);
document.getElementById('fit').onclick=()=>{resetSelection();fitAll();};
document.getElementById('clear').onclick=()=>{search.value='';filter.value='';resetSelection();};
document.getElementById('table-toggle').onclick=()=>{const t=document.getElementById('table-view');t.classList.toggle('open');document.getElementById('table-toggle').setAttribute('aria-pressed',String(t.classList.contains('open')));};
document.addEventListener('keydown',e=>{if(e.key==='Escape'){resetSelection();document.getElementById('table-view').classList.remove('open');}});
window.addEventListener('resize',()=>setBox({...box,h:box.w*root.clientHeight/root.clientWidth}));
renderList();overviewDetails();drawEdges();fitAll();
window.NYX_ARCHITECTURE={data:DATA,selectFile,showFlow,fitAll,fitBounds,get selected(){return selected;}};
