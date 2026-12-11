// 雾港钟楼谋杀案 —— Nyx 原生卡交互调查终端（ESM）
const IMG = name => `/nyx-assets/pkg/native/img/${name}.webp`;

const SCENES = [
  {
    id: 'scene_exterior',
    title: '星穹钟楼 · 暴风雪夜',
    short: '钟楼外景',
    img: 'scene_exterior',
    desc: '1936 年冬，浓雾与暴风雪封锁雾港渡轮。午夜十二点的钟声刚刚落下，钟楼顶层传来一声清脆的玻璃碎裂声。',
    action: '我和沈璃站在钟楼大厅，重新核对午夜前后众人的位置与暴风雪封港的时间线。',
  },
  {
    id: 'scene_study',
    title: '顶层密室书房（第一现场）',
    short: '密室书房',
    img: 'scene_study',
    desc: '厚重橡木门从内部插销反锁，高窗被积雪封死。霍华德倒在书桌旁，地上散落破碎红酒杯与齿轮图纸，空气中有淡淡苦杏仁味。',
    action: '我进入顶层密室书房，仔细勘查门内插销、书桌上的齿轮图纸、死者左手腕以及地上的碎酒杯。',
  },
  {
    id: 'scene_gears',
    title: '钟楼巨型齿轮室',
    short: '巨型齿轮室',
    img: 'scene_gears',
    desc: '紧邻书房上方的巨大机械空间，黄铜齿轮在冷月光下缓缓咬合。一根极细的断裂钢琴丝正垂挂在通往书房通风口的滑轮上。',
    action: '我提灯登上钟楼巨型齿轮室，检查通往书房天花板的通风口、滑轮与断裂的钢琴丝。',
  },
  {
    id: 'scene_cellar',
    title: '地下酒窖与锅炉房',
    short: '地下锅炉房',
    img: 'scene_cellar',
    desc: '潮湿砖拱与炽热的铸铁煤炉。炉口灰烬边残留着半烧毁的羊皮纸边缘，角落里滚落着一只深蓝色医用玻璃药瓶。',
    action: '我下到地下酒窖与锅炉房，翻检煤炉灰烬中的残页，并搜查角落里的药瓶与可疑遗落物。',
  },
];

const SUSPECTS = [
  {
    id: 'victor',
    name: '维克多·克莱因',
    role: '侄子 · 落魄画家',
    img: 'suspect_victor',
    varKey: 'trust_victor',
    alibi: '声称 11:40 起一直在二楼画室，但袖口沾有杏仁油稀释剂，且欠下巨额赌债。',
    prompt: '我找到维克多·克莱因，追问他 11:30 在书房与霍华德争吵的内容，以及他袖口上的杏仁油画稀释剂气味。',
  },
  {
    id: 'evelyn',
    name: '伊芙琳·万斯',
    role: '私人秘书',
    img: 'suspect_evelyn',
    varKey: 'trust_evelyn',
    alibi: '声称 11:45 至 12:00 在整理账册，掌握保险箱密码，神情冷静得令人起疑。',
    prompt: '我单独盘问伊芙琳·万斯，质询她霍华德修改遗嘱草案的具体内容，以及 11:45 到 11:55 她究竟去过哪里。',
  },
  {
    id: 'marcus',
    name: '马库斯·布莱克',
    role: '家庭医生',
    img: 'suspect_marcus',
    varKey: 'trust_marcus',
    alibi: '声称 11:40 为霍华德配完安神药后便在一楼客厅烤火，却对死者的真实死因闪烁其词。',
    prompt: '我转向马库斯·布莱克医生，请他详细说明 11:40 为霍华德用药的流程，并追问尸体上为何没有典型氰化物中毒的樱桃红尸斑。',
  },
  {
    id: 'arthur',
    name: '老亚瑟',
    role: '钟楼守钟人',
    img: 'suspect_arthur',
    varKey: 'trust_arthur',
    alibi: '熟悉整座钟楼的齿轮机关与通风通道，神色慌张，似乎在替某人隐瞒什么。',
    prompt: '我放缓语气安抚老亚瑟，询问他午夜钟声敲响前齿轮室是否传出过异常响动，以及他为何如此害怕说出实情。',
  },
];

const CLUES = [
  {
    id: 'clue_watch',
    title: '停摆的黄铜怀表（11:48）',
    img: 'evidence_watch',
    hint: '调查方向：在顶层密室书房检查死者随身物品与时间线。',
    desc: '表盖凹陷，指针死死停在 11:48——比众人听见碎杯声的 11:55 早了整整 7 分钟！',
    present: '我拿出停在 11:48 的裂纹黄铜怀表向众人质证：如果霍华德在 11:48 就已倒地，11:55 响起的玻璃碎裂声究竟是谁制造的？',
  },
  {
    id: 'clue_wire',
    title: '齿轮室断裂的钢琴丝',
    img: 'scene_gears',
    hint: '调查方向：登上钟楼巨型齿轮室检查通风口与滑轮。',
    desc: '细如发丝的钢丝穿过书房通风孔连向门栓，11:55 预鸣齿轮转动时自动拉上插销并撞落酒杯，构成延时密室！',
    present: '我展示从巨型齿轮室滑轮取下的断裂钢琴丝：顶层书房根本不是凶手逃走的密室，而是借 11:55 钟楼预鸣齿轮自动反锁的延时机关！',
  },
  {
    id: 'clue_vial',
    title: '钴蓝药瓶与氯化钾残液',
    img: 'scene_cellar',
    hint: '调查方向：搜查地下锅炉房角落并核对毒物气味来源。',
    desc: '酒杯里的苦杏仁味来自维克多的杏仁油画稀释剂，而非氰化物；锅炉房角落发现的钴蓝药瓶残留着高浓度氯化钾！',
    present: '我举起在锅炉房找到的钴蓝氯化钾药瓶：苦杏仁味只是误导视听的杏仁油画溶剂，真正令霍华德心脏骤停的是注射用的氯化钾！',
  },
  {
    id: 'clue_will',
    title: '半烧毁遗嘱草案与银袖扣',
    img: 'evidence_will',
    hint: '调查方向：翻检地下锅炉房煤炉灰烬与遗落物。',
    desc: '伊芙琳确实烧毁了不利于自己的遗嘱草案，但灰烬旁沾煤灰的旧银袖扣证明当晚另有他人先一步来焚烧过医疗旧档。',
    present: '我摊开半烧毁的遗嘱草案与煤灰银袖扣，追问伊芙琳在锅炉房烧毁文件时，是否注意到炉内早就烧过别的纸张。',
  },
  {
    id: 'clue_needle',
    title: '左手腕表带下的细微针孔',
    img: 'scene_study',
    hint: '调查方向：在密室书房仔细复检死者手腕与尸检细节。',
    desc: '表带遮盖下有一处极细的新鲜静脉注射针孔，手法老练精准——绝非外行所能为，直指专业医生。',
    present: '我指向霍华德左手腕表带下方的细微针孔：只有精通静脉注射的人，才能在几秒内以安神剂为名注入致命剂量的氯化钾！',
  },
  {
    id: 'clue_ledger',
    title: '12 年前的海港诊所旧病历',
    img: 'evidence_will',
    hint: '调查方向：从老亚瑟或伊芙琳口中深挖十二年前的雾港旧案。',
    desc: '12 年前马库斯医生的妻女死于霍华德工厂违规排毒事故，霍华德用钱压下真相，并在遗嘱中企图将罪责推给亡者。',
    present: '我翻开 12 年前的海港诊所旧病历记录：马库斯医生，这就是你蛰伏十二年、借星穹钟楼亲手复仇的真正原因！',
  },
];

const METHODS = [
  { id: 'poison_wine', label: '在红酒中下氰化物后从窗户逃离' },
  { id: 'clockwork_kcl', label: '11:48 注射氯化钾 + 11:55 齿轮钢琴丝延时反锁密室' },
  { id: 'secret_passage', label: '利用书架暗门潜入刺杀' },
];

const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({
  '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;'
}[c]));

export async function activate({ sdk: nyx, root }) {
  const state = {
    tab: 'scene',
    vars: {},
    lightbox: null,
    toast: '',
    toastTimer: null,
    accuseSuspect: 'marcus',
    accuseMethod: 'clockwork_kcl',
    seenReplies: new Set(),
    disposed: false,
  };
  const disposers = [];

  const getNum = (k, fallback) => {
    const v = state.vars[k];
    return typeof v === 'number' && Number.isFinite(v) ? v : fallback;
  };
  const getStr = (k, fallback) => {
    const v = state.vars[k];
    return typeof v === 'string' && v ? v : fallback;
  };
  const hasClue = id => state.vars[id] === true;
  const unlockedClues = () => CLUES.filter(c => hasClue(c.id));

  function showToast(msg) {
    state.toast = msg;
    clearTimeout(state.toastTimer);
    render();
    state.toastTimer = setTimeout(() => {
      state.toast = '';
      render();
    }, 2200);
  }

  async function refreshVars() {
    if (state.disposed) return;
    try {
      const scope = await nyx.variables.readScope('chat');
      if (scope && typeof scope === 'object') {
        state.vars = { ...scope };
      }
    } catch (_) {}
    render();
    updateSuggestions().catch(() => {});
  }

  async function patchVars(patch) {
    if (state.disposed) return;
    state.vars = { ...state.vars, ...patch };
    render();
    try {
      await nyx.variables.patchScope('chat', patch);
    } catch (_) {
      for (const [k, v] of Object.entries(patch)) {
        try { await nyx.variables.write(k, v); } catch (_) {}
      }
    }
    updateSuggestions().catch(() => {});
  }

  async function fillDraft(text, toastMsg) {
    if (typeof nyx.chat?.sendMessage === 'function') {
      try {
        await nyx.chat.sendMessage(text);
        showToast(toastMsg || '已发送调查指令');
        return;
      } catch (_) {}
    }
    try {
      await nyx.chat.setDraft(text);
      showToast(toastMsg || '已填入调查指令，点击发送即可推进');
    } catch (_) {
      showToast('无法写入输入框，请手动输入');
    }
  }

  let suggestionHandles = [];
  async function updateSuggestions() {
    if (state.disposed) return;
    for (const h of suggestionHandles) {
      try { await h.dispose(); } catch (_) {}
    }
    suggestionHandles = [];
    const ending = getStr('ending', 'none');
    const found = unlockedClues().length;
    const sceneId = getStr('current_scene', 'scene_study');
    const items = ending !== 'none'
      ? [
          { id: 'sg-epilogue', label: '与沈璃复盘全案细节', text: '沈璃，趁着晨雾未散，我们再把整起星穹钟楼案的细节复盘一遍吧。' },
          { id: 'sg-after', label: '询问众人的后续命运', text: '案件结束后，维克多、伊芙琳和老亚瑟接下来会如何面对雾港的黎明？' },
        ]
      : found >= 4
      ? [
          { id: 'sg-accuse', label: '召集众人展开最终推理', text: '沈璃，证据已经齐备。召集所有人在钟楼大厅集合，我要当场揭穿密室诡计与真凶！' },
          { id: 'sg-check', label: '和沈璃核对核心矛盾', text: '沈璃，帮我对照目前找到的证物，确认一下时间线和凶手漏洞还有没有遗漏。' },
          { id: 'sg-marcus', label: '逼问马库斯医生', text: '我盯着马库斯医生，要求他解释 11:48 怀表停摆与尸体手腕针孔的关联。' },
        ]
      : sceneId === 'scene_study'
      ? [
          { id: 'sg-watch', label: '勘查怀表与手腕', text: '我俯身细看霍华德跌碎的黄铜怀表表盘，并拨开他的左手腕表带检查皮肤。' },
          { id: 'sg-gears', label: '前往巨型齿轮室', text: '我注意到书房天花板上方有通风口，决定和沈璃一起登上巨型齿轮室查看。' },
          { id: 'sg-evelyn', label: '盘问伊芙琳秘书', text: '我向伊芙琳出示书桌上的遗嘱线索，追问她 11:45 到 11:55 的真实行踪。' },
        ]
      : [
          { id: 'sg-study', label: '返回顶层密室书房', text: '我回到顶层密室书房，重新检查反锁的门栓和地上的碎酒杯。' },
          { id: 'sg-cellar', label: '搜查地下锅炉房', text: '我前往地下酒窖与锅炉房，检查煤炉灰烬里是否藏着被烧毁的证据。' },
          { id: 'sg-arthur', label: '安抚并询问老亚瑟', text: '我私下找到老亚瑟，向他保证安全，请他说出午夜钟楼齿轮室的异常。' },
        ];
    for (const item of items) {
      try {
        const handle = await nyx.ui.register({
          id: item.id,
          slot: 'composerSuggestions',
          label: item.label,
          metadata: { text: item.text },
        });
        suggestionHandles.push(handle);
      } catch (_) {}
    }
  }

  function partnerQuote() {
    const ending = getStr('ending', 'none');
    if (ending === 'truth') return { img: 'char_realization', text: '「漂亮，搭档！星穹钟楼的迷雾终于彻底散开了。」' };
    if (ending === 'bad') return { img: 'char_sadness', text: '「真凶借着暴风雪逃脱了……我们漏掉了最关键的齿轮机关。」' };
    const found = unlockedClues().length;
    const tension = getNum('tension', 20);
    if (tension >= 75) return { img: 'char_nervousness', text: '「小心！有人察觉我们太接近真相了，赶紧锁定决定性证物。」' };
    if (found >= 4) return { img: 'char_realization', text: `「已集齐 ${found}/6 条线索，证据链基本闭合！随时可以切到【指认】页揭穿真凶。」` };
    if (found >= 2) return { img: 'char_curiosity', text: `「进度不错（${found}/6）。别忘了去齿轮室和地下锅炉房，密室秘密就藏在结构里。」` };
    return { img: 'char_neutral', text: '「先别被苦杏仁味骗了。点上方场景或嫌疑人，我们一条条拆穿谎言。」' };
  }

  function renderSceneTab() {
    const ending = getStr('ending', 'none');
    const curId = getStr('current_scene', 'scene_study');
    const scene = SCENES.find(s => s.id === curId) || SCENES[0];
    const heroImg = ending === 'truth' ? 'ending_truth' : ending === 'bad' ? 'ending_bad' : scene.img;
    const heroTitle = ending === 'truth'
      ? '真结局 · 雾散星穹'
      : ending === 'bad'
      ? '坏结局 · 迷雾未散'
      : scene.title;
    const heroDesc = ending === 'truth'
      ? '晨曦穿透雾港浓雾，马库斯医生承认了十二年复仇与延时密室手法。你与沈璃在钟楼露台迎来黎明。'
      : ending === 'bad'
      ? '错误的指认让真凶趁乱逃入暴风雪。星穹钟楼的大钟仍在寒风中低鸣，真相沉入雾海。'
      : scene.desc;
    const partner = partnerQuote();

    return `
      <div class="scene-switcher">
        ${SCENES.map(s => `<button class="chip ${s.id === curId ? 'active' : ''}" data-act="scene" data-id="${s.id}">${esc(s.short)}</button>`).join('')}
      </div>
      <div class="scene-layout">
        <div class="scene-hero" data-act="zoom" data-img="${heroImg}" data-title="${esc(heroTitle)}" data-desc="${esc(heroDesc)}">
          <img src="${IMG(heroImg)}" alt="${esc(heroTitle)}" />
          <span class="zoom-hint">查看大图</span>
        </div>
        <div class="scene-info">
          <h3>${esc(heroTitle)}</h3>
          <p>${esc(heroDesc)}</p>
          <div class="action-row">
            <button class="btn primary" data-act="investigate" data-id="${scene.id}">前往调查此处</button>
            <button class="btn" data-act="tab" data-id="clues">证物 (${unlockedClues().length}/6)</button>
          </div>
        </div>
      </div>
      <div class="partner-strip">
        <img src="${IMG(partner.img)}" alt="沈璃" data-act="zoom" data-img="${partner.img}" data-title="侦探搭档 · 沈璃" data-desc="${esc(partner.text)}" />
        <div class="quote"><b>沈璃：</b>${esc(partner.text)}</div>
      </div>
    `;
  }

  function renderSuspectsTab() {
    return `<div class="card-grid">${SUSPECTS.map(s => {
      const trust = Math.max(0, Math.min(100, getNum(s.varKey, 45)));
      return `
        <div class="suspect-card">
          <img src="${IMG(s.img)}" alt="${esc(s.name)}" data-act="zoom" data-img="${s.img}" data-title="${esc(s.name)} · ${esc(s.role)}" data-desc="${esc(s.alibi)}" />
          <div class="suspect-body">
            <div class="suspect-head">
              <strong>${esc(s.name)}</strong>
              <span>信任 ${trust}%</span>
            </div>
            <div class="trust-bar"><div class="trust-fill" style="width:${trust}%"></div></div>
            <div class="suspect-desc">${esc(s.role)} · ${esc(s.alibi)}</div>
            <button class="btn" data-act="ask" data-id="${s.id}">盘问此人</button>
          </div>
        </div>
      `;
    }).join('')}</div>`;
  }

  function renderCluesTab() {
    return `<div class="card-grid">${CLUES.map(c => {
      const unlocked = hasClue(c.id);
      return `
        <div class="clue-card ${unlocked ? '' : 'locked'}">
          <div class="clue-thumb">
            ${unlocked
              ? `<img src="${IMG(c.img)}" alt="${esc(c.title)}" data-act="zoom" data-img="${c.img}" data-title="${esc(c.title)}" data-desc="${esc(c.desc)}" />`
              : '?'}
          </div>
          <div class="suspect-body">
            <div class="clue-title">${unlocked ? esc(c.title) : '未解锁线索'}</div>
            <div class="clue-text">${esc(unlocked ? c.desc : c.hint)}</div>
            ${unlocked ? `<button class="btn" data-act="present" data-id="${c.id}">质证此证物</button>` : ''}
          </div>
        </div>
      `;
    }).join('')}</div>`;
  }

  function renderAccuseTab() {
    const ending = getStr('ending', 'none');
    const found = unlockedClues().length;
    if (ending !== 'none') {
      const isTruth = ending === 'truth';
      const perfect = isTruth && found >= 6;
      const img = isTruth ? 'ending_truth' : 'ending_bad';
      return `
        <div class="ending-banner">
          <img src="${IMG(img)}" alt="结局 CG" data-act="zoom" data-img="${img}" data-title="${isTruth ? '真结局 · 雾散星穹' : '坏结局 · 迷雾未散'}" data-desc="${isTruth ? '十二年尘封旧案终得昭雪，雾港迎来黎明。' : '凶手逃入暴风雪夜，真相被浓雾吞没。'}" />
          <div>
            <h3 style="margin:0 0 4px;color:var(--gold)">${isTruth ? (perfect ? '完美真结局 · 神探之眼' : '真结局 · 雾散星穹') : '坏结局 · 迷雾未散'}</h3>
            <p style="margin:0 0 8px;font-size:11.5px">${isTruth
              ? '你精准锁定了马库斯医生与 11:48 氯化钾注射 + 11:55 齿轮钢琴丝延时反锁诡计！'
              : '你的指认未能击破真正的延时密室手法，真凶趁乱逃入了暴风雪。'}</p>
            <button class="btn" data-act="reset-ending">重新推理指认</button>
          </div>
        </div>
      `;
    }
    const ready = found >= 4;
    return `
      <div class="accuse-box">
        <h3>最终推理指认终端（已收集线索 ${found}/6）</h3>
        <div style="font-size:11px;color:var(--mist)">至少收集 4 条关键证物后方可发起正式指认；集齐 6 条线索可触发完美评价。</div>
        <div class="accuse-row">
          <div>
            <label style="display:block;font-size:10.5px;color:var(--muted);margin-bottom:3px">指认真凶</label>
            <select id="sel-suspect">
              ${SUSPECTS.map(s => `<option value="${s.id}" ${s.id === state.accuseSuspect ? 'selected' : ''}>${esc(s.name)}（${esc(s.role)}）</option>`).join('')}
            </select>
          </div>
          <div>
            <label style="display:block;font-size:10.5px;color:var(--muted);margin-bottom:3px">核心作案手法</label>
            <select id="sel-method">
              ${METHODS.map(m => `<option value="${m.id}" ${m.id === state.accuseMethod ? 'selected' : ''}>${esc(m.label)}</option>`).join('')}
            </select>
          </div>
        </div>
        <div class="action-row">
          <button class="btn ${ready ? 'danger' : ''}" data-act="submit-accuse" ${ready ? '' : 'disabled'}>
            ${ready ? '提交最终指认并结案' : `还差 ${4 - found} 条线索解锁指认`}
          </button>
        </div>
      </div>
    `;
  }

  function render() {
    if (state.disposed) return;
    const found = unlockedClues().length;
    const mins = getNum('time_minutes', 0);
    const hh = String(Math.floor(mins / 60) % 24).padStart(2, '0');
    const mm = String(mins % 60).padStart(2, '0');
    const tension = getNum('tension', 20);

    let bodyHtml = '';
    if (state.tab === 'scene') bodyHtml = renderSceneTab();
    else if (state.tab === 'suspects') bodyHtml = renderSuspectsTab();
    else if (state.tab === 'clues') bodyHtml = renderCluesTab();
    else bodyHtml = renderAccuseTab();

    const lb = state.lightbox;
    root.innerHTML = `
      <div class="topbar">
        <div class="tabs">
          <button class="tab-btn ${state.tab === 'scene' ? 'active' : ''}" data-act="tab" data-id="scene">现场</button>
          <button class="tab-btn ${state.tab === 'suspects' ? 'active' : ''}" data-act="tab" data-id="suspects">嫌疑人</button>
          <button class="tab-btn ${state.tab === 'clues' ? 'active' : ''}" data-act="tab" data-id="clues">证物 ${found}/6</button>
          <button class="tab-btn ${state.tab === 'accuse' ? 'active' : ''}" data-act="tab" data-id="accuse">指认</button>
        </div>
        <div class="meta-pill">
          <span>00:${mm === '00' && hh === '00' ? '05' : `${hh}:${mm}`.slice(-5)}</span>
          <span>紧张 <strong>${tension}%</strong></span>
        </div>
      </div>
      <div class="body">${bodyHtml}</div>
      ${lb ? `
        <div class="lightbox" data-act="close-zoom">
          <img src="${IMG(lb.img)}" alt="${esc(lb.title)}" />
          <div class="lightbox-meta">
            <h4>${esc(lb.title)}</h4>
            <p>${esc(lb.desc)}</p>
            <button class="btn primary" data-act="close-zoom">关闭大图</button>
          </div>
        </div>
      ` : ''}
      ${state.toast ? `<div class="toast">${esc(state.toast)}</div>` : ''}
    `;
  }

  root.addEventListener('change', event => {
    if (event.target?.id === 'sel-suspect') state.accuseSuspect = event.target.value;
    if (event.target?.id === 'sel-method') state.accuseMethod = event.target.value;
  });

  root.addEventListener('click', async event => {
    const el = event.target.closest('[data-act]');
    if (!el || el.disabled) return;
    const act = el.dataset.act;
    const id = el.dataset.id;

    if (act === 'tab') {
      state.tab = id;
      render();
    } else if (act === 'scene') {
      await patchVars({ current_scene: id });
      showToast('已切换勘查视图');
    } else if (act === 'investigate') {
      const s = SCENES.find(x => x.id === id);
      if (s) {
        await patchVars({ current_scene: s.id });
        await fillDraft(s.action, `已填入【${s.short}】调查指令`);
      }
    } else if (act === 'ask') {
      const s = SUSPECTS.find(x => x.id === id);
      if (s) await fillDraft(s.prompt, `已填入对【${s.name}】的盘问`);
    } else if (act === 'present') {
      const c = CLUES.find(x => x.id === id);
      if (c) await fillDraft(c.present, `已填入证物【${c.title}】质证`);
    } else if (act === 'zoom') {
      state.lightbox = { img: el.dataset.img, title: el.dataset.title, desc: el.dataset.desc };
      render();
    } else if (act === 'close-zoom') {
      state.lightbox = null;
      render();
    } else if (act === 'submit-accuse') {
      const found = unlockedClues().length;
      if (found < 4) return;
      const isTruth = state.accuseSuspect === 'marcus' && state.accuseMethod === 'clockwork_kcl';
      const ending = isTruth ? 'truth' : 'bad';
      await patchVars({
        ending,
        phase: isTruth ? '结案·真结局' : '结案·坏结局',
        tension: isTruth ? 10 : 100,
      });
      const suspect = SUSPECTS.find(s => s.id === state.accuseSuspect);
      const method = METHODS.find(m => m.id === state.accuseMethod);
      const speech = isTruth
        ? `【最终推理指认】我站起身，在沈璃配合下当众指认真正的凶手是【${suspect.name}】！作案手法是：${method.label}。所有证物都已指向你，马库斯医生，请交代十二年前的真相吧！`
        : `【最终推理指认】我当众指认凶手是【${suspect.name}】，手法为：${method.label}！`;
      await fillDraft(speech, isTruth ? '真结局已解锁！发送宣言查看高潮演绎' : '指认偏差……发送查看结局');
    } else if (act === 'reset-ending') {
      await patchVars({ ending: 'none', phase: '深度调查', tension: 55 });
      showToast('已重置指认状态，可重新推理');
    }
  });

  // 解析 AI 回复中的隐式状态标签，自动解锁证物、切换场景、更新信任度
  async function parseReplyTags(text, key) {
    if (!text || state.seenReplies.has(key)) return;
    state.seenReplies.add(key);
    const patch = {};
    let newClues = 0;

    for (const m of text.matchAll(/\[CLUE:(clue_[a-z]+)\]/gi)) {
      const cid = m[1].toLowerCase();
      if (CLUES.some(c => c.id === cid) && !hasClue(cid)) {
        patch[cid] = true;
        newClues++;
      }
    }
    for (const m of text.matchAll(/\[SCENE:(scene_[a-z]+)\]/gi)) {
      const sid = m[1].toLowerCase();
      if (SCENES.some(s => s.id === sid)) patch.current_scene = sid;
    }
    for (const m of text.matchAll(/\[TRUST:(victor|evelyn|marcus|arthur):([+-]?\d{1,3})\]/gi)) {
      const k = `trust_${m[1].toLowerCase()}`;
      const delta = Number(m[2]);
      if (Number.isFinite(delta)) {
        patch[k] = Math.max(0, Math.min(100, getNum(k, 45) + delta));
      }
    }
    for (const m of text.matchAll(/\[TENSION:([+-]?\d{1,3})\]/gi)) {
      const delta = Number(m[1]);
      if (Number.isFinite(delta)) {
        patch.tension = Math.max(0, Math.min(100, getNum('tension', 20) + delta));
      }
    }

    const totalClues = CLUES.filter(c => patch[c.id] === true || hasClue(c.id)).length;
    if (totalClues !== getNum('clues_found', 0)) {
      patch.clues_found = totalClues;
      if (getStr('ending', 'none') === 'none') {
        patch.phase = totalClues >= 4 ? '终局指认' : totalClues >= 2 ? '深度调查' : '现场初勘';
      }
    }
    if (Object.keys(patch).length > 0) {
      await patchVars(patch);
      if (newClues > 0) showToast(`发现 ${newClues} 条新证物！已收入证物室`);
    }
  }

  // 注册提示词处理器：同步当前线索/场景并执行防剧透约束
  try {
    disposers.push(await nyx.extensions.registerPromptProcessor({
      id: 'fogport-mystery-state',
      priority: 10,
      callback: ({ fragments }) => {
        if (state.disposed) return fragments;
        const found = unlockedClues();
        const curScene = SCENES.find(s => s.id === getStr('current_scene', 'scene_study')) || SCENES[1];
        const ending = getStr('ending', 'none');
        const note = [
          '【雾港钟楼推理状态同步（系统裁判指令，禁止在正文中复述）】',
          `当前场景：${curScene.title}（${curScene.id}）｜阶段：${getStr('phase', '现场初勘')}｜已解锁线索：${found.length}/6｜紧张度：${getNum('tension', 20)}%｜结局状态：${ending}`,
          `已获证物：${found.length ? found.map(c => `${c.title}(${c.id})`).join('、') : '无'}`,
          '防剧透规则：除非玩家主动探索到对应细节或已进入结案指认阶段，否则绝不可提前泄露真凶（马库斯医生）或延时钢琴丝密室手法；让沈璃通过敏锐提问引导玩家自己发现破绽。',
          '状态回传协议：',
          '1) 每次回复开头或末尾输出一个原生表情标签 [expression:neutral|curiosity|surprise|realization|nervousness|sadness] 以切换沈璃立绘。',
          '2) 当玩家在对话中确实勘查并发现某条新线索时，在回复末尾附带对应隐式标签（仅限首次发现）：[CLUE:clue_watch] [CLUE:clue_wire] [CLUE:clue_vial] [CLUE:clue_will] [CLUE:clue_needle] [CLUE:clue_ledger]。',
          '3) 场景切换时附带 [SCENE:scene_exterior|scene_study|scene_gears|scene_cellar]；信任度或紧张度变化时可附 [TRUST:victor:+10] 或 [TENSION:+10]。',
        ].join('\n');
        return [...fragments, note];
      },
    }));
  } catch (_) {}

  // 注册回复处理器：自动捕获状态标签
  try {
    disposers.push(await nyx.extensions.registerReplyProcessor({
      id: 'fogport-mystery-parser',
      priority: 10,
      callback: async ctx => {
        await parseReplyTags(ctx?.text || '', `${ctx?.messageId ?? ''}:${(ctx?.text || '').length}`);
      },
    }));
  } catch (_) {}

  // 订阅聊天完成与变量变更事件
  try {
    const off1 = await nyx.events.subscribe('chat.reply.completed', {}, () => { refreshVars(); });
    disposers.push({ dispose: off1 });
  } catch (_) {}

  await refreshVars();

  return async () => {
    state.disposed = true;
    clearTimeout(state.toastTimer);
    for (const h of suggestionHandles) {
      try { await h.dispose(); } catch (_) {}
    }
    for (const d of disposers) {
      try { await d.dispose(); } catch (_) {}
    }
  };
}
