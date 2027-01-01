const IMAGE_ROOT = '/nyx-assets/pkg/native/img/';
const IMAGE = name => `${IMAGE_ROOT}${name}`;
const STATE_KEY = 'saltwater_state_v1';
const MAX_LOG = 8;

const MATERIAL_IDS = ['seal', 'coil', 'cloth', 'battery', 'carbon', 'glass'];
const MATERIALS = {
  seal: {
    name: '密封圈',
    mark: '圈',
    source: '水面打捞 · 家电层',
    use: '手压泵、抄网，也可交订单或收购',
    desc: '从旧洗衣机上拆下来的橡胶圈，边缘没裂，按一按还弹手。',
  },
  coil: {
    name: '铜线圈',
    mark: '铜',
    source: '水面打捞 · 家电层',
    use: '手压泵、鱼竿、头灯，也可交订单或收购',
    desc: '铜线绕得密实，擦掉绿锈就能上机。阿焊说这是硬通货。',
  },
  cloth: {
    name: '防水布',
    mark: '布',
    source: '水面打捞 · 生活层',
    use: '鱼竿、抄网，也可交订单或收购',
    desc: '厚帆布浸过桐油，补船、做网兜都结实，雨天还有股焦油味。',
  },
  battery: {
    name: '旧电池',
    mark: '电',
    source: '家电层 · 水面打捞',
    use: '头灯，也可交订单或收购',
    desc: '外壳有锈，电量还剩一截。拍两下能用，拍三下就未必了。',
  },
  carbon: {
    name: '活性炭包',
    mark: '炭',
    source: '水面打捞 · 两条下潜路线',
    use: '手压泵，也可交订单或收购',
    desc: '净水除味都少不了它。泡过水得先晒透，不然只会把整锅水染黑。',
  },
  glass: {
    name: '玻璃瓶',
    mark: '瓶',
    source: '水面打捞 · 生活层 · 发票偶尔叼回',
    use: '可交旧货订单，或每日收购',
    desc: '瓶口完整，装满水能照见人影。街坊拿它装灯、插花或腌酸菜。',
  },
};

const TOOL_SLOTS = [
  { id: 'water', name: '净水槽' },
  { id: 'catch', name: '捕捞槽' },
  { id: 'dive', name: '下潜槽' },
];

const TOOLS = {
  pump: {
    name: '手压增压泵',
    slot: 'water',
    fameRequired: 0,
    effect: '每次净水多出 1 桶',
    cost: { scrap: 6, items: { carbon: 1, coil: 1 } },
  },
  net: {
    name: '加长抄网',
    slot: 'catch',
    fameRequired: 0,
    effect: '打捞多出 2 份废料，并每次多带 1 件材料',
    cost: { scrap: 6, items: { cloth: 2, seal: 1 } },
  },
  rod: {
    name: '伸缩鱼竿',
    slot: 'catch',
    fameRequired: 4,
    effect: '每次钓鱼多收 1 条',
    cost: { scrap: 4, items: { coil: 1, cloth: 1 } },
  },
  lamp: {
    name: '防水头灯',
    slot: 'dive',
    fameRequired: 10,
    effect: '下潜多带 2 份废料，并额外带回 1 件材料',
    cost: { scrap: 5, items: { battery: 1, coil: 1 } },
  },
};

const DIVE_ROUTES = [
  {
    id: 'appliance',
    name: '家电层',
    tag: '零件与线圈',
    reward: '废料较多，材料偏向铜线圈、旧电池、密封圈和活性炭包',
    items: ['coil', 'battery', 'seal', 'carbon'],
  },
  {
    id: 'living',
    name: '生活层',
    tag: '布料与玻璃',
    reward: '硬币较多，材料偏向防水布、玻璃瓶、活性炭包和密封圈',
    items: ['cloth', 'glass', 'carbon', 'seal'],
  },
];

const SALVAGE_POOL = ['seal', 'coil', 'cloth', 'battery', 'carbon', 'glass'];
const INVOICE_POOL = ['glass', 'cloth', 'seal', 'carbon'];
const ORDER_MATERIAL_POOL = ['seal', 'coil', 'cloth', 'battery', 'carbon', 'glass'];
const RELATION_IDS = ['ahan', 'xiaoman', 'xiaolaba', 'pang', 'fapiao'];
const RELATION_NAMES = {
  ahan: '阿焊',
  xiaoman: '杜小满',
  xiaolaba: '小喇叭',
  pang: '庞站长',
  fapiao: '发票',
};

const STORY_EVENTS = [
  {
    id: 'school-card',
    title: '漂来的校牌',
    text: '清晨，一块写着“二年三班”的校牌撞在船边，背后系着一条干燥的红围巾。小喇叭收到一段断断续续的寻人广播。',
    choices: [
      {
        id: 'shelter',
        label: '把校牌和围巾挂到天台',
        hint: '淡水 -1 · 口碑 +2 · 小满更愿意替你找人',
        cost: { water: 1 },
        gain: { fame: 2 },
        relationship: { xiaoman: 1 },
        memory: '供水社把一块校牌和红围巾挂在天台，答应替失主留灯。',
      },
      {
        id: 'broadcast',
        label: '让小喇叭插播寻人',
        hint: '精力 -1 · 硬币 +2 · 小喇叭记你一次人情',
        cost: { energy: 1 },
        gain: { coins: 2 },
        relationship: { xiaolaba: 1 },
        memory: '小喇叭为一块校牌插播寻人，后来有人沿着电台的杂音找来。',
      },
      {
        id: 'keep',
        label: '先把东西收进船舱',
        hint: '废料 +1 · 不欠人情，但也没有新线索',
        gain: { scrap: 1 },
        memory: '那块校牌被收进船舱，等一个说得出班级和围巾颜色的人来认领。',
      },
    ],
  },
  {
    id: 'ahan-weld',
    title: '焊缝里的硬币',
    text: '阿焊在净化器底座里敲出一枚旧硬币。她说这是上个船主留下的工钱，应该拿来买材料，还是留给来讨债的人？',
    choices: [
      {
        id: 'repair',
        label: '把钱换成一块好钢板',
        hint: '废料 -2 · 口碑 +1 · 阿焊把最平的桌沿留给你',
        cost: { scrap: 2 },
        gain: { fame: 1 },
        relationship: { ahan: 1 },
        memory: '阿焊把焊缝里的旧硬币换成钢板，修好后把桌沿最平的位置留给玩家。',
      },
      {
        id: 'sell',
        label: '拿去卖，先把账做大',
        hint: '硬币 +5 · 阿焊以后报价更硬',
        gain: { coins: 5 },
        relationship: { ahan: -1 },
        memory: '那枚旧硬币被卖掉换了五枚新钱，阿焊记住玩家先算账再讲情。',
      },
      {
        id: 'wait',
        label: '把硬币压在账本下',
        hint: '不改变库存 · 留下一个以后再问的旧账',
        memory: '旧硬币暂时压在账本下面，阿焊说等有人来报出它的年份。',
      },
    ],
  },
  {
    id: 'market-lantern',
    title: '水下商场的灯箱',
    text: '夜里水面下亮了一盏半沉的灯箱，里面滚着一串还会闪的招牌字。小满说那一层以前是生活用品区，里面的东西不一定都坏了。',
    choices: [
      {
        id: 'dive',
        label: '让小满记下灯箱位置',
        hint: '精力 -1 · 玻璃瓶 +1 · 小满记住这次路线',
        cost: { energy: 1 },
        gainItems: { glass: 1 },
        relationship: { xiaoman: 1 },
        memory: '小满沿着会闪的灯箱下潜，带回一只完整玻璃瓶，并记住了生活层的入口。',
      },
      {
        id: 'mark',
        label: '让小喇叭把位置说给街坊',
        hint: '口碑 +2 · 以后可能有人拿新消息来换水',
        gain: { fame: 2 },
        relationship: { xiaolaba: 1 },
        memory: '小喇叭播出了水下灯箱的位置，街坊开始拿各自听来的旧地图来换一杯水。',
      },
      {
        id: 'leave',
        label: '先不碰，免得招来麻烦',
        hint: '不消耗资源 · 灯箱会在账本里留一天',
        memory: '那盏灯箱没有被碰，水下的闪光整晚映在火锅锅底。',
      },
    ],
  },
  {
    id: 'roof-dinner',
    title: '屋顶上的开张饭',
    text: '邻居们把各自舍不得吃的东西摆到屋顶：半条鱼、一把葱、三只不一样的碗。有人提议把第一顿饭做成供水社的规矩。',
    choices: [
      {
        id: 'share',
        label: '拿水和鱼一起开锅',
        hint: '淡水 -1 · 鱼 -1 · 口碑 +3 · 街坊会记住这顿饭',
        cost: { water: 1, fish: 1 },
        gain: { fame: 3 },
        relationship: { ahan: 1, xiaoman: 1, fapiao: 1 },
        memory: '供水社用一桶水和一条鱼开了张饭，屋顶从此多了一张不收押金的桌子。',
      },
      {
        id: 'charge',
        label: '把开张饭做成一张菜单',
        hint: '硬币 +5 · 庞站长说你终于像个生意人',
        gain: { coins: 5 },
        relationship: { pang: 1 },
        memory: '开张饭被写成了菜单，第一位付钱的客人坚持把这叫“入股”。',
      },
      {
        id: 'observe',
        label: '先看大家各自带了什么',
        hint: '玻璃瓶 +1 · 记下谁愿意先伸手帮忙',
        gainItems: { glass: 1 },
        memory: '玩家没有急着开锅，先看清了每个人带来的东西和不肯说出口的缺口。',
      },
    ],
  },
  {
    id: 'radio-letter',
    title: '收音机里的陌生人',
    text: '收音机突然接进一个陌生频道。对方只说“我有一船旧电池”，随后问供水社是不是还记得某个已经沉下去的地名。',
    choices: [
      {
        id: 'answer',
        label: '回话，先问电池从哪来',
        hint: '精力 -1 · 旧电池 +1 · 小喇叭替你记住频道',
        cost: { energy: 1 },
        gainItems: { battery: 1 },
        relationship: { xiaolaba: 1 },
        memory: '供水社回了陌生频道，换来一枚旧电池和一个沉没地名；小喇叭记住了对方的杂音。',
      },
      {
        id: 'trade',
        label: '把这事转给庞站长',
        hint: '硬币 +3 · 庞站长欠你一个消息',
        gain: { coins: 3 },
        relationship: { pang: 1 },
        memory: '陌生频道被转给庞站长，他用三枚硬币买下消息，并说以后听见那个地名先告诉玩家。',
      },
      {
        id: 'quiet',
        label: '关小音量，继续做自己的事',
        hint: '不消耗资源 · 只把频道杂音留在记忆里',
        memory: '那段陌生频道没有被追问，杂音像潮水一样退掉，只留下一个沉没地名。',
      },
    ],
  },
];

const DAY_SIGNS = [
  {
    id: 'tide',
    name: '顺潮日',
    headline: '打捞多一件',
    blurb: '潮水把好东西推到船舷边，水面打捞每次多 1 份废料。',
  },
  {
    id: 'sun',
    name: '晒水日',
    headline: '净水多一桶',
    blurb: '太阳把甲板晒得发白，今天每次净水多出 1 桶淡水。',
  },
  {
    id: 'fog',
    name: '鱼群日',
    headline: '钓鱼多一条',
    blurb: '雾里全是鱼背划水的声响，今天每次钓鱼多 1 条鱼。',
  },
  {
    id: 'market',
    name: '水上集市',
    headline: '订单多卖两枚',
    blurb: '各条浮船都来赶集，今天每张订单多结 2 枚硬币。',
  },
];

const CUSTOMERS = [
  { name: '顶楼理发店', note: '老板要把一桶水留给明天相亲的客人。' },
  { name: '夜班渡船', note: '船工们刚换班，先灌满水壶再睡觉。' },
  { name: '天台幼儿园', note: '老师拿量杯分水，孩子们负责给每只杯子排队。' },
  { name: '旧衣铺', note: '老板娘拿新洗的窗帘换一桶能烧开的水。' },
  { name: '自行车修理摊', note: '师傅说喝完这桶就替供水社免费紧一遍螺丝。' },
  { name: '广播船厨房', note: '小喇叭的锅里还差一勺能见底的清水。' },
  { name: '晒台合唱队', note: '排练完人人都得润嗓子，领队保证绝不跑调。' },
  { name: '水培葱摊', note: '摊主想留一桶给新长的葱苗，回头送一把葱。' },
  { name: '摄影棚天台', note: '摄影师要去拍一对在水上办酒席的新人。' },
  { name: '面摊夫妻', note: '面汤不能浑，客人拿空桶来排队时还自带板凳。' },
  { name: '修伞铺', note: '老板把补好的大伞靠在门边，专等供水社来送货。' },
  { name: '流浪猫观察站', note: '值班员说猫可以不洗，装水的大盆必须洗。' },
];

const ORDER_QUOTES = [
  '“不用挑最清的，能照见碗底就行。”',
  '“送到时晃晃桶，我们就知道这一路没洒。”',
  '“上回那桶很甜，这回准备拿来招待客人。”',
  '“你家的水桶比门牌好认，沿着敲桶声找就行。”',
];

const RADIO_SPOTS = [
  { name: '整栋楼凑单', quote: '“听见广播了，我们整层楼把桶排成了一条队。”' },
  { name: '婚礼筹备组', quote: '“酒席可以少上一道菜，洗完碗的水不能少。”' },
  { name: '新开张澡堂', quote: '“先送三桶救急，招牌洗亮以后给你留个雅座。”' },
  { name: '浮岛合唱团', quote: '“我们拿合唱抵一部分水钱，保证只唱一段。”' },
];

const DRAFTS = {
  ahan: '我蹲到阿焊的焊机旁，问她今天这台净化器哪里最费劲，顺手把账本摊给她看。',
  xiaoman: '我把今天的鱼和缺的零件摆到杜小满面前，问她这顿鱼饭想怎么吃，下水先摸哪一片商场。',
  xiaolaba: '小喇叭，今天电台里有什么新客？帮我把社里最拿得出手的水说成一条让人愿意上门的广告。',
  pang: '庞站长，借你家船跑货的价怎么算？我先听听你今天的口径，再决定换不换这一筐废料。',
  fapiao: '发票，今天甲板上又少了几个瓶盖？你领我去看看，顺便聊聊你觉得谁最会藏吃的。',
};

const esc = value => String(value ?? '').replace(/[&<>"']/g, character => ({
  '&': '&amp;',
  '<': '&lt;',
  '>': '&gt;',
  '"': '&quot;',
  "'": '&#39;',
}[character]));

function hashNumber(value) {
  let hash = 2166136261;
  const text = String(value);
  for (let index = 0; index < text.length; index += 1) {
    hash ^= text.charCodeAt(index);
    hash = Math.imul(hash, 16777619) >>> 0;
  }
  return hash >>> 0;
}

function integer(value, fallback, minimum, maximum) {
  const numeric = typeof value === 'number' ? value : Number(value);
  if (!Number.isFinite(numeric)) return fallback;
  return Math.max(minimum, Math.min(maximum, Math.trunc(numeric)));
}

function textValue(value, fallback, maximum = 180) {
  return typeof value === 'string' && value.trim()
    ? value.trim().slice(0, maximum)
    : fallback;
}

function signFor(day) {
  return DAY_SIGNS[hashNumber(`sign:${day}`) % DAY_SIGNS.length];
}

function maxEnergy(game) {
  const deck = integer(game?.deck, 1, 1, 999);
  return 4 + Math.floor((deck - 1) / 2);
}

function makeOrder(day, index) {
  const seed = hashNumber(`order:${day}:${index}`);
  const customer = CUSTOMERS[(hashNumber(`customer:${day}`) + index * 3) % CUSTOMERS.length];
  const demandTier = Math.min(3, Math.floor((day - 1) / 16));
  const need = 2 + seed % 3 + Math.min(2, demandTier);
  const unitPrice = 3 + Math.min(3, Math.floor((day - 1) / 20));
  const coins = need * unitPrice + 1 + (seed >>> 4) % 3 + (signFor(day).id === 'market' ? 2 : 0);
  const fame = 1 + (seed >>> 7) % 2 + (need >= 5 ? 1 : 0);
  const itemNeed = day % 2 === 0 && index === 2
    ? ORDER_MATERIAL_POOL[(seed >>> 12) % ORDER_MATERIAL_POOL.length]
    : '';
  return {
    id: `d${day}-${index}`,
    customer: customer.name,
    note: customer.note,
    quote: ORDER_QUOTES[(seed >>> 11) % ORDER_QUOTES.length],
    need,
    coins,
    fame,
    itemNeed,
    itemBonusCoins: itemNeed ? 6 : 0,
    itemBonusFame: itemNeed ? 1 : 0,
    done: false,
  };
}

function createDayOrders(day) {
  return [makeOrder(day, 0), makeOrder(day, 1), makeOrder(day, 2)];
}

function makeRadioOrder(game) {
  const seed = hashNumber(`radio:${game.day}:${game.radio}`);
  const spot = RADIO_SPOTS[(seed >>> 3) % RADIO_SPOTS.length];
  const need = 2 + Math.min(4, Math.floor((game.radio - 1) / 2));
  const coins = 8 + game.radio * 3 + 2 + seed % 4 + (signFor(game.day).id === 'market' ? 2 : 0);
  const fame = 2 + Math.min(2, Math.floor(game.radio / 3));
  return {
    id: `radio-${game.day}`,
    customer: `广播客 · ${spot.name}`,
    note: '小喇叭在节目里多念了一遍地址，这桌客人循着广播找上了门。',
    quote: spot.quote,
    need,
    coins,
    fame,
    itemNeed: '',
    itemBonusCoins: 0,
    itemBonusFame: 0,
    done: false,
  };
}

function normalizeOrder(raw, index, day) {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return null;
  const need = integer(raw.need, 2, 1, 99);
  const originalId = typeof raw.id === 'string' ? raw.id : '';
  const id = /^[A-Za-z0-9_-]{1,80}$/.test(originalId) ? originalId : `kept-${day}-${index}`;
  const itemNeed = typeof raw.itemNeed === 'string' && MATERIALS[raw.itemNeed] ? raw.itemNeed : '';
  return {
    id,
    customer: textValue(raw.customer, '未署名邻居', 60),
    note: textValue(raw.note, '有人把空桶放在门口，等供水社顺路送一桶。', 180),
    quote: textValue(raw.quote, ORDER_QUOTES[index % ORDER_QUOTES.length], 180),
    need,
    coins: integer(raw.coins, need * 3 + 1, 1, 999999999),
    fame: integer(raw.fame, 1, 0, 999999),
    itemNeed,
    itemBonusCoins: itemNeed ? integer(raw.itemBonusCoins, 6, 0, 99) : 0,
    itemBonusFame: itemNeed ? integer(raw.itemBonusFame, 1, 0, 99) : 0,
    done: raw.done === true,
  };
}

function normalizeGame(raw) {
  const source = raw && typeof raw === 'object' && !Array.isArray(raw) ? raw : {};
  const day = integer(source.day, 1, 1, 99999999);
  const deck = integer(source.deck, 1, 1, 999);
  let orders = Array.isArray(source.orders)
    ? source.orders
      .slice(0, 5)
      .map((order, index) => normalizeOrder(order, index, day))
      .filter(Boolean)
    : [];
  if (!orders.length) orders = createDayOrders(day);
  const usedOrderIds = new Set();
  orders = orders.map((order, index) => {
    if (!usedOrderIds.has(order.id)) {
      usedOrderIds.add(order.id);
      return order;
    }
    return { ...order, id: `${order.id}-${index}` };
  });
  const logs = Array.isArray(source.log)
    ? source.log
      .filter(item => typeof item === 'string' && item.trim())
      .map(item => item.trim().slice(0, 220))
      .slice(-MAX_LOG)
    : [];
  const seenTags = Array.isArray(source.seenTags)
    ? source.seenTags
      .filter(item => typeof item === 'string' && item)
      .slice(-24)
    : [];
  const rawItems = source.items && typeof source.items === 'object' && !Array.isArray(source.items)
    ? source.items
    : {};
  const items = {};
  for (const id of MATERIAL_IDS) {
    items[id] = integer(rawItems[id], 0, 0, 999999);
  }
  const rawTools = source.tools && typeof source.tools === 'object' && !Array.isArray(source.tools)
    ? source.tools
    : {};
  const tools = {};
  for (const id of Object.keys(TOOLS)) tools[id] = rawTools[id] === true;
  const rawEquipped = source.equipped && typeof source.equipped === 'object' && !Array.isArray(source.equipped)
    ? source.equipped
    : {};
  const equipped = {};
  for (const slot of TOOL_SLOTS) {
    const candidate = rawEquipped[slot.id];
    equipped[slot.id] = typeof candidate === 'string'
      && TOOLS[candidate]
      && TOOLS[candidate].slot === slot.id
      && tools[candidate]
      ? candidate
      : '';
  }
  const rawCounters = source.counters && typeof source.counters === 'object' && !Array.isArray(source.counters)
    ? source.counters
    : {};
  const rawRelations = source.relations && typeof source.relations === 'object' && !Array.isArray(source.relations)
    ? source.relations
    : {};
  const relations = {};
  for (const id of RELATION_IDS) {
    relations[id] = integer(rawRelations[id], 0, -9, 99);
  }
  const storyLog = Array.isArray(source.storyLog)
    ? source.storyLog
      .filter(item => item && typeof item === 'object' && !Array.isArray(item))
      .map(item => ({
        day: integer(item.day, 0, 0, 99999999),
        eventId: textValue(item.eventId, '', 60),
        choiceId: textValue(item.choiceId, '', 60),
        title: textValue(item.title, '今日插曲', 80),
        memory: textValue(item.memory, '', 220),
      }))
      .filter(item => item.day > 0 && item.eventId && item.choiceId && item.memory)
      .slice(-36)
    : [];
  const energyLimit = 4 + Math.floor((deck - 1) / 2);
  return {
    version: 2,
    day,
    energy: integer(source.energy, energyLimit, 0, energyLimit),
    coins: integer(source.coins, 24, 0, 999999999),
    water: integer(source.water, 6, 0, 999999999),
    scrap: integer(source.scrap, 4, 0, 999999999),
    fish: integer(source.fish, 1, 0, 999999999),
    fame: integer(source.fame, 0, 0, 999999999),
    purifier: integer(source.purifier, 1, 1, 999),
    radio: integer(source.radio, 1, 1, 999),
    deck,
    served: integer(source.served, 0, 0, 999999999),
    diveTicket: source.diveTicket === 1 || source.diveTicket === true ? 1 : 0,
    radioUsed: source.radioUsed === true,
    pangUsed: source.pangUsed === true,
    gooseUsed: source.gooseUsed === true,
    items,
    tools,
    equipped,
    counters: {
      salvage: integer(rawCounters.salvage, 0, 0, 999999),
      dive: integer(rawCounters.dive, 0, 0, 999999),
    },
    relations,
    storyLog,
    marketUsed: source.marketUsed === true,
    orders,
    log: logs.length ? logs : [`第${day}天 · 锅里有水，甲板有活，咸鱼供水社照常开张。`],
    seenTags,
    autoChat: source.autoChat !== false,
    lastAction: textValue(source.lastAction, '', 260),
  };
}

function storedGame(scope) {
  const value = scope && typeof scope === 'object' ? scope[STATE_KEY] : null;
  if (typeof value === 'string') {
    try {
      return JSON.parse(value);
    } catch (_) {
      return null;
    }
  }
  return value && typeof value === 'object' ? value : null;
}

function pushLog(game, text) {
  game.log = [...game.log, `第${game.day}天 · ${text}`].slice(-MAX_LOG);
}

function stop(message) {
  const error = new Error(message);
  error.coop = true;
  throw error;
}

function spendEnergy(game, amount = 1) {
  if (game.energy < amount) stop('今天精力用完了，打烊过夜再接着干。');
  game.energy -= amount;
}

function upgradeCost(kind, level) {
  if (kind === 'purifier') return { coins: 12 + level * 8, scrap: 4 + level * 2 };
  if (kind === 'radio') return { coins: 9 + level * 5, scrap: 3 + level * 2 };
  return { coins: 14 + level * 6, scrap: 4 + level * 2 };
}

function upgradeName(kind) {
  if (kind === 'purifier') return '海水净化器';
  if (kind === 'radio') return '收音机与广播';
  return '火锅桌甲板';
}

function hasTool(game, id) {
  return game.tools[id] === true;
}

function equippedTool(game, id) {
  const tool = TOOLS[id];
  return Boolean(tool && game.equipped[tool.slot] === id);
}

function toolSlotName(tool) {
  const slot = TOOL_SLOTS.find(item => item.id === tool.slot);
  return slot ? slot.name : '工具槽';
}

function routeById(id) {
  return DIVE_ROUTES.find(route => route.id === id) || null;
}

function storyFor(game) {
  return STORY_EVENTS[hashNumber(`story:${game.day}`) % STORY_EVENTS.length];
}

function storyResolution(game) {
  const event = storyFor(game);
  return game.storyLog.find(item => item.day === game.day && item.eventId === event.id) || null;
}

function storyOptionAvailable(game, option) {
  return Object.entries(option.cost || {}).every(([kind, amount]) => (game[kind] || 0) >= amount)
    && Object.entries(option.costItems || {}).every(([id, amount]) => (game.items[id] || 0) >= amount);
}

function storyResourceLabel(kind) {
  return {
    energy: '精力',
    water: '淡水',
    coins: '硬币',
    scrap: '废料',
    fish: '鱼',
    fame: '口碑',
  }[kind] || kind;
}

function storyEffectLabel(bucket, itemBucket, sign = 1) {
  const labels = [];
  for (const [kind, amount] of Object.entries(bucket || {})) {
    if (!amount) continue;
    labels.push(`${storyResourceLabel(kind)} ${sign > 0 ? '+' : '-'}${Math.abs(amount)}`);
  }
  for (const [id, amount] of Object.entries(itemBucket || {})) {
    if (!amount || !MATERIALS[id]) continue;
    labels.push(`${MATERIALS[id].name} ${sign > 0 ? '+' : '-'}${Math.abs(amount)}`);
  }
  return labels.join(' · ');
}

function resolveStory(game, choiceId) {
  const event = storyFor(game);
  if (storyResolution(game)) stop('今天这件插曲已经有结果了，去看看账本。');
  const option = event.choices.find(item => item.id === choiceId);
  if (!option) stop('这件插曲没有这个选项。');
  if (!storyOptionAvailable(game, option)) stop('这项决定需要的东西还没备齐。');
  for (const [kind, amount] of Object.entries(option.cost || {})) {
    game[kind] = Math.max(0, (game[kind] || 0) - amount);
  }
  for (const [id, amount] of Object.entries(option.costItems || {})) {
    game.items[id] = Math.max(0, (game.items[id] || 0) - amount);
  }
  for (const [kind, amount] of Object.entries(option.gain || {})) {
    game[kind] = Math.max(0, (game[kind] || 0) + amount);
  }
  for (const [id, amount] of Object.entries(option.gainItems || {})) {
    game.items[id] = Math.max(0, (game.items[id] || 0) + amount);
  }
  for (const [id, amount] of Object.entries(option.relationship || {})) {
    if (RELATION_IDS.includes(id)) {
      game.relations[id] = integer((game.relations[id] || 0) + amount, 0, -9, 99);
    }
  }
  game.storyLog = [...game.storyLog, {
    day: game.day,
    eventId: event.id,
    choiceId: option.id,
    title: event.title,
    memory: option.memory,
  }].slice(-36);
  pushLog(game, `${event.title}：${option.memory}`);
  return {
    toast: option.memory,
    summary: `处理了今日插曲「${event.title}」，选择「${option.label}」：${option.memory}`,
    sceneLabel: `今日插曲 · ${event.title}`,
    sceneText: `关于今天「${event.title}」的事，我选了「${option.label}」——${option.memory} 我抬头看大家的反应。`,
    autoSend: true,
  };
}

function collectDrops(game, materialIds) {
  const totals = {};
  for (const id of materialIds) {
    if (!MATERIALS[id]) continue;
    const current = integer(game.items[id], 0, 0, 999999);
    if (current >= 999999) continue;
    totals[id] = (totals[id] || 0) + 1;
    game.items[id] = current + 1;
  }
  return Object.entries(totals)
    .map(([id, count]) => `${MATERIALS[id].name}×${count}`)
    .join('、');
}

function expectedWater(game, sign = signFor(game.day)) {
  return 2 + game.purifier + (sign.id === 'sun' ? 1 : 0) + (equippedTool(game, 'pump') ? 1 : 0);
}

function expectedFish(game, sign = signFor(game.day)) {
  return 1 + Math.floor(game.deck / 3) + (sign.id === 'fog' ? 1 : 0) + (equippedTool(game, 'rod') ? 1 : 0);
}

function expectedScrap(game, sign = signFor(game.day)) {
  return 2 + game.deck + (sign.id === 'tide' ? 1 : 0) + (equippedTool(game, 'net') ? 2 : 0);
}

function makeMarketQuote(game) {
  const seed = hashNumber(`market:${game.day}`);
  const materialId = MATERIAL_IDS[(seed >>> 5) % MATERIAL_IDS.length];
  const price = 4
    + ((seed >>> 9) % 3)
    + Math.floor(game.fame / 8)
    + (signFor(game.day).id === 'market' ? 2 : 0);
  return { materialId, price };
}

function produceWater(game) {
  spendEnergy(game);
  const gained = expectedWater(game);
  game.water += gained;
  pushLog(game, `净化器咕嘟了一轮，淡水 +${gained}。`);
  return {
    toast: `净出 ${gained} 桶淡水，锅边还挂着热气。`,
    summary: `刚用净化器净出 ${gained} 桶淡水，现在库存 ${game.water} 桶。`,
    sceneLabel: `刚净出 ${gained} 桶淡水`,
    sceneText: `我刚守着净化器烧出一锅淡水，新进了 ${gained} 桶，现在一共存着 ${game.water} 桶。我抹了把额头的蒸汽，问阿焊机器听着还顺不顺。`,
    autoSend: false,
  };
}

function catchFish(game) {
  spendEnergy(game);
  const gained = expectedFish(game);
  game.fish += gained;
  pushLog(game, `鱼竿猛点了两下，鱼篓 +${gained}。`);
  return {
    toast: `收进 ${gained} 条鱼，小满已经往灶边看了。`,
    summary: `刚甩竿钓上 ${gained} 条鱼，现在鱼篓里共 ${game.fish} 条。`,
    sceneLabel: `刚钓上 ${gained} 条鱼`,
    sceneText: `我刚从火锅桌边甩竿拉上来 ${gained} 条活鱼，鱼篓里一共 ${game.fish} 条。我提着鱼晃了晃，问小满这顿想怎么烧。`,
    autoSend: false,
  };
}

function salvageScrap(game) {
  spendEnergy(game);
  const gained = expectedScrap(game);
  game.scrap += gained;
  const seed = hashNumber(`salvage:${game.day}:${game.counters.salvage}`);
  const firstToday = game.counters.salvage === 0;
  game.counters.salvage += 1;
  const drops = [];
  if (firstToday || seed % 100 < 55) {
    drops.push(SALVAGE_POOL[(seed >>> 3) % SALVAGE_POOL.length]);
  }
  if (equippedTool(game, 'net')) {
    drops.push(SALVAGE_POOL[(seed >>> 7) % SALVAGE_POOL.length]);
  }
  const found = collectDrops(game, drops);
  pushLog(game, `网兜拖回 ${gained} 份废料${found ? `，还带回 ${found}` : ''}。`);
  return {
    toast: `捞到 ${gained} 份废料${found ? `，带回 ${found}` : ''}。`,
    summary: `刚在水面捞回 ${gained} 份废料${found ? `与 ${found}` : ''}，现在有废料 ${game.scrap} 份。`,
    sceneLabel: found ? `捞回 ${found}` : `捞回 ${gained} 份废料`,
    sceneText: `我刚用网兜从漂过来的杂物堆里拖回 ${gained} 份废料${found ? `，里头还夹着 ${found}` : ''}。我把湿淋淋的东西摊在甲板上，喊大家过来挑挑看。`,
    autoSend: false,
  };
}

function feedXiaoman(game) {
  if (game.diveTicket > 0) stop('小满已经吃完鱼饭，选家电层或生活层下水吧。');
  if (game.fish < 1) stop('冰箱里没有鱼，先去钓一条再请小满吃鱼饭。');
  game.fish -= 1;
  game.diveTicket = 1;
  pushLog(game, '杜小满吃完鱼饭，把脚蹼踢得啪啪响，准备下水。');
  return {
    toast: '小满满血复活：去她的卡片选家电层或生活层下潜。',
    summary: '刚请杜小满吃了一顿热鱼饭，她套上脚蹼等选家电层或生活层下潜。',
    sceneLabel: '请杜小满吃鱼饭',
    sceneText: '我把刚出锅的热鱼饭推给杜小满。她吃得干干净净，把脚蹼敲得啪啪响，我问她今天家电层和生活层哪边水下更好摸。',
    autoSend: true,
  };
}

function dive(game, routeId) {
  const route = routeById(routeId);
  if (!route) stop('水下没有这条路线。');
  if (game.diveTicket < 1) stop('先请小满吃一碗鱼饭，她才肯下水。');
  spendEnergy(game);
  const seed = hashNumber(`dive:${game.day}:${route.id}:${game.counters.dive}:${game.served}:${game.coins}:${game.scrap}`);
  const lamp = equippedTool(game, 'lamp');
  const scrap = (route.id === 'appliance' ? 4 + game.deck * 2 : 2 + game.deck) + (lamp ? 2 : 0);
  const coins = route.id === 'appliance'
    ? 5 + Math.floor((game.deck - 1) / 2) + seed % 5
    : 7 + Math.floor((game.deck - 1) / 2) + (seed >>> 2) % 4;
  const bonusFish = (seed >>> 13) % 4 === 0 ? 1 : 0;
  const drops = [route.items[(seed >>> 5) % route.items.length]];
  if (lamp) drops.push(route.items[(seed >>> 9) % route.items.length]);
  game.scrap += scrap;
  game.coins += coins;
  game.fish += bonusFish;
  game.diveTicket = 0;
  game.counters.dive += 1;
  const found = collectDrops(game, drops);
  pushLog(game, `小满从${route.name}带回 ${scrap} 份废料、${coins} 枚硬币、${found}${bonusFish ? `，还兜住 ${bonusFish} 条鱼` : ''}。`);
  return {
    toast: `这一趟带回废料 +${scrap}、硬币 +${coins}、${found}${bonusFish ? `、鱼 +${bonusFish}` : ''}。`,
    summary: `刚让小满下潜${route.name}，带回废料 ${scrap}、硬币 ${coins}、${found}${bonusFish ? `和 ${bonusFish} 条鱼` : ''}。`,
    sceneLabel: `下潜${route.name}返航`,
    sceneText: `杜小满刚从水下${route.name}钻出来，哗啦一下把兜里的废料、${coins} 枚硬币和 ${found}${bonusFish ? `，外加 ${bonusFish} 条鱼` : ''}倒在甲板上。我递给她干毛巾，问底下这趟撞见什么稀奇东西没。`,
    autoSend: true,
  };
}

function advertise(game) {
  if (game.radioUsed) stop('今天的广播时段已经用过了，明天再开麦。');
  spendEnergy(game);
  const order = makeRadioOrder(game);
  game.orders = [...game.orders, order].slice(-4);
  game.radioUsed = true;
  pushLog(game, `小喇叭念完广告，${order.customer.replace('广播客 · ', '')}当场订了 ${order.need} 桶水。`);
  return {
    toast: `广播招来一张新单：${order.customer}需要 ${order.need} 桶淡水。`,
    summary: `请小喇叭开麦播广告，招来新订单「${order.customer}」（需 ${order.need} 桶淡水）。`,
    sceneLabel: '小喇叭开麦招客',
    sceneText: `我请小喇叭开麦给咸鱼供水社念了一段广告，电台里立刻来了张新单——「${order.customer}」要 ${order.need} 桶水。我凑到收音机边听她怎么跟听众吹牛。`,
    autoSend: true,
  };
}

function tradeScrap(game) {
  if (game.pangUsed) stop('庞站长今天的顺风船已经开走了。');
  if (game.coins < 3) stop('还差几枚硬币，先送一单水再来换货。');
  game.coins -= 3;
  game.scrap += 4;
  game.pangUsed = true;
  pushLog(game, '庞站长收下三枚硬币，把一筐零件推过来，筐底还多垫了一块好钢板。');
  return {
    toast: '硬币 -3，废料 +4。庞站长坚持这叫“友情统购价”。',
    summary: '用 3 枚硬币向庞站长换回 4 份废料。',
    sceneLabel: '向庞站长换废料',
    sceneText: '我数出 3 枚硬币拍在船舷上，从庞站长那儿换来一筐 4 份废料。我拎起筐底掂了掂，问他这回有没有把旧门板也算进“友情统购价”。',
    autoSend: true,
  };
}

function petGoose(game) {
  if (game.gooseUsed) stop('发票已经巡视过两圈，正忙着整理领结。');
  const seed = hashNumber(`goose:${game.day}`);
  const scrap = seed % 2;
  game.coins += 1;
  game.scrap += scrap;
  let found = '';
  if ((seed >>> 2) % 100 < 45) {
    found = collectDrops(game, [INVOICE_POOL[(seed >>> 8) % INVOICE_POOL.length]]);
  }
  game.gooseUsed = true;
  pushLog(game, `发票从翅膀底下抖出 1 枚硬币${scrap ? '和 1 份废料' : ''}${found ? `，还叼着 ${found}` : ''}，神情十分坦荡。`);
  return {
    toast: `发票贡献硬币 +1${scrap ? '、废料 +1' : ''}${found ? `、${found}` : ''}，并拒绝解释来源。`,
    summary: `摸了一把大白鹅发票，从翅膀下抖出 1 枚硬币${scrap ? '、1 份废料' : ''}${found ? `和 ${found}` : ''}。`,
    sceneLabel: '盘点大白鹅发票',
    sceneText: `我顺手摸了把甲板巡视员大白鹅“发票”，结果它从翅膀底下抖出 1 枚硬币${scrap ? '和 1 份废料' : ''}${found ? `，嘴里还叼着 ${found}` : ''}。我捏着赃物，问旁边的人这鹅今天又去哪条船顺东西了。`,
    autoSend: true,
  };
}

function serveOrder(game, orderId) {
  const order = game.orders.find(item => item.id === orderId);
  if (!order) stop('这张订单已经换掉了，看看新单吧。');
  if (order.done) stop('这一单已经送过了。');
  if (game.water < order.need) stop(`还差 ${order.need - game.water} 桶淡水，先去净水。`);
  if (order.itemNeed && !MATERIALS[order.itemNeed]) stop('这张订单的旧货写错了，先换一张新单。');
  if (order.itemNeed && (game.items[order.itemNeed] || 0) < 1) {
    stop(`这一单还要捎 1 份${MATERIALS[order.itemNeed].name}，背包里暂时没有。`);
  }
  game.water -= order.need;
  if (order.itemNeed) game.items[order.itemNeed] -= 1;
  const coinGain = order.coins + (order.itemNeed ? order.itemBonusCoins : 0);
  const fameGain = order.fame + (order.itemNeed ? order.itemBonusFame : 0);
  game.coins += coinGain;
  game.fame += fameGain;
  game.served += 1;
  order.done = true;
  const goods = order.itemNeed ? `和 1 份${MATERIALS[order.itemNeed].name}` : '';
  pushLog(game, `把 ${order.need} 桶水${goods}送到${order.customer}，收到 ${coinGain} 枚硬币，口碑 +${fameGain}。`);
  return {
    toast: `订单完成：硬币 +${coinGain}，口碑 +${fameGain}。`,
    summary: `刚送完「${order.customer}」的订单（${order.need} 桶淡水${goods}），收到 ${coinGain} 枚硬币、口碑 +${fameGain}。`,
    sceneLabel: `送完「${order.customer}」的订单`,
    sceneText: `我把 ${order.need} 桶淡水${goods}送到了「${order.customer}」手里，结清了 ${coinGain} 枚硬币返船。我把硬币哗啦倒进铁盒里，跟甲板上的人念叨这一趟的见闻。`,
    autoSend: true,
  };
}

function craftTool(game, toolId) {
  const tool = TOOLS[toolId];
  if (!tool) stop('工作台上没有这张图纸。');
  if (hasTool(game, toolId)) stop(`${tool.name}已经做好了，不用重复开工。`);
  if (game.fame < tool.fameRequired) {
    stop(`口碑还差 ${tool.fameRequired - game.fame} 点，街坊才肯把${tool.name}的图纸交出来。`);
  }
  if (game.scrap < tool.cost.scrap) stop(`废料还差 ${tool.cost.scrap - game.scrap} 份。`);
  for (const [id, amount] of Object.entries(tool.cost.items || {})) {
    if ((game.items[id] || 0) < amount) {
      stop(`${MATERIALS[id].name}还差 ${amount - (game.items[id] || 0)} 份。`);
    }
  }
  game.scrap -= tool.cost.scrap;
  for (const [id, amount] of Object.entries(tool.cost.items || {})) {
    game.items[id] -= amount;
  }
  game.tools[toolId] = true;
  const autoEquipped = !game.equipped[tool.slot];
  if (autoEquipped) game.equipped[tool.slot] = toolId;
  pushLog(game, `阿焊照着图纸做出${tool.name}${autoEquipped ? `，当场装进${toolSlotName(tool)}` : '，先放到工具架上'}。`);
  return {
    toast: autoEquipped
      ? `${tool.name}做好了，已经装进${toolSlotName(tool)}。`
      : `${tool.name}做好了，已放到工具架，随时可以换上。`,
    summary: `让阿焊做出了新工具「${tool.name}」${autoEquipped ? `并装进${toolSlotName(tool)}` : '，放在工具架上'}。`,
    sceneLabel: `做好新工具「${tool.name}」`,
    sceneText: `阿焊照着图纸刚把「${tool.name}」敲出来${autoEquipped ? `，顺手就装进了${toolSlotName(tool)}` : '，摆在工具架上'}。我拿起来掂了掂手感，夸了她一句手艺真稳。`,
    autoSend: true,
  };
}

function toggleTool(game, toolId) {
  const tool = TOOLS[toolId];
  if (!tool) stop('工具架上没有这件工具。');
  if (!hasTool(game, toolId)) stop(`${tool.name}还没做出来，先去工作台看看配方。`);
  if (game.equipped[tool.slot] === toolId) {
    game.equipped[tool.slot] = '';
    pushLog(game, `把${tool.name}从${toolSlotName(tool)}卸下来，收进工具架。`);
    return {
      toast: `已卸下${tool.name}，这项加成暂时停用。`,
      summary: `把「${tool.name}」从${toolSlotName(tool)}卸下来收进工具架。`,
      sceneLabel: `卸下「${tool.name}」`,
      sceneText: `我把「${tool.name}」从${toolSlotName(tool)}卸下来收进工具架，打算腾出位子换别的活儿。`,
      autoSend: false,
    };
  }
  const previous = game.equipped[tool.slot];
  game.equipped[tool.slot] = toolId;
  pushLog(game, previous
    ? `把${TOOLS[previous].name}换下，装上${tool.name}。`
    : `把${tool.name}装进${toolSlotName(tool)}。`);
  return {
    toast: previous
      ? `已换上${tool.name}，${TOOLS[previous].name}留在工具架上。`
      : `${tool.name}已经装进${toolSlotName(tool)}。`,
    summary: previous
      ? `把「${TOOLS[previous].name}」换下，装上了「${tool.name}」。`
      : `把「${tool.name}」装进了${toolSlotName(tool)}。`,
    sceneLabel: `换上「${tool.name}」`,
    sceneText: previous
      ? `我把「${TOOLS[previous].name}」收起来，换上了「${tool.name}」，准备接着干今天的活。`
      : `我把「${tool.name}」装进了${toolSlotName(tool)}，试着挥了两下。`,
    autoSend: false,
  };
}

function sellMarketItem(game) {
  if (game.marketUsed) stop('庞站长今天已经收过货，明天再把行情牌翻过来。');
  const quote = makeMarketQuote(game);
  const material = MATERIALS[quote.materialId];
  if ((game.items[quote.materialId] || 0) < 1) stop(`庞站长今天只收${material.name}，背包里正好没有。`);
  game.marketUsed = true;
  game.items[quote.materialId] -= 1;
  game.coins += quote.price;
  pushLog(game, `把 1 份${material.name}卖给庞站长，换回 ${quote.price} 枚硬币。他强调这是今日最高价。`);
  return {
    toast: `成交：${material.name} -1，硬币 +${quote.price}。`,
    summary: `按今日行情把 1 份${material.name}卖给庞站长，换回 ${quote.price} 枚硬币。`,
    sceneLabel: `卖给庞站长 1 份${material.name}`,
    sceneText: `我把 1 份${material.name}按今日行情牌卖给了庞站长，当场收了 ${quote.price} 枚硬币。我问他明天准备把哪样旧货标成紧俏货。`,
    autoSend: true,
  };
}

function upgrade(game, kind) {
  if (!['purifier', 'radio', 'deck'].includes(kind)) stop('这里没有这种改造。');
  const level = game[kind];
  const cost = upgradeCost(kind, level);
  if (game.coins < cost.coins) stop(`硬币还差 ${cost.coins - game.coins} 枚。`);
  if (game.scrap < cost.scrap) stop(`废料还差 ${cost.scrap - game.scrap} 份。`);
  game.coins -= cost.coins;
  game.scrap -= cost.scrap;
  game[kind] = level + 1;
  pushLog(game, `阿焊把${upgradeName(kind)}升到第 ${game[kind]} 档，收工时拍掉了一手铁锈。`);
  return {
    toast: `${upgradeName(kind)}升到第 ${game[kind]} 档。`,
    summary: `让阿焊把${upgradeName(kind)}升级到第 ${game[kind]} 档。`,
    sceneLabel: `${upgradeName(kind)}升到第 ${game[kind]} 档`,
    sceneText: `阿焊刚把${upgradeName(kind)}改造升级到了第 ${game[kind]} 档，收工时拍掉一手铁锈。我凑过去看新焊好的接口，问她这下能多顶几天的浪。`,
    autoSend: true,
  };
}

function closeDay(game) {
  const finishedDay = game.day;
  const unfinished = game.orders.filter(order => !order.done).length;
  pushLog(game, `第${finishedDay}天的灯熄了。${unfinished ? `剩 ${unfinished} 张旧单自动退场，` : '订单全部送完，'}大家睡了个好觉。`);
  game.day += 1;
  game.energy = maxEnergy(game);
  game.orders = createDayOrders(game.day);
  game.diveTicket = 0;
  game.radioUsed = false;
  game.pangUsed = false;
  game.gooseUsed = false;
  game.marketUsed = false;
  game.counters = { salvage: 0, dive: 0 };
  const sign = signFor(game.day);
  const story = storyFor(game);
  return {
    toast: `第 ${game.day} 天开张：精力补满，订单也换新了。`,
    summary: `第 ${finishedDay} 天收摊过夜，现在是第 ${game.day} 天（${sign.name}·${sign.headline}），新插曲是「${story.title}」。`,
    sceneLabel: `进入第 ${game.day} 天 · ${sign.name}`,
    sceneText: `第 ${finishedDay} 天熄灯收摊，一觉醒来已经是第 ${game.day} 天。今天海上是${sign.name}（${sign.headline}），我伸着懒腰掀开船棚，看看谁起得最早，顺便打听今天「${story.title}」是怎么回事。`,
    autoSend: true,
  };
}

function buildPersonTalk(game, id) {
  const quote = makeMarketQuote(game);
  const quoteName = MATERIALS[quote.materialId].name;
  const pending = game.orders.filter(order => !order.done).length;
  if (id === 'ahan') {
    return `阿焊，今天第 ${game.day} 天，净化器现在第 ${game.purifier} 档、船上还有 ${game.scrap} 份废料。我把账本摊给你看，咱先改哪一块最划算？`;
  }
  if (id === 'xiaoman') {
    if (game.diveTicket > 0) {
      return '小满，鱼饭刚下肚，今天家电层和生活层哪边水流更稳？你先给我透个底，咱挑条好路线下潜。';
    }
    return `小满，鱼篓里现在有 ${game.fish} 条鱼。你先说今天想吃啥做法的鱼饭，顺便说说楼下商场最近漂来什么好货。`;
  }
  if (id === 'xiaolaba') {
    return `小喇叭，现在还剩 ${pending} 张送水单，${game.radioUsed ? '刚播完那段广告反响怎么样' : '今天电台里有什么新动静'}？咱聊聊海面上最近谁最缺水。`;
  }
  if (id === 'pang') {
    return `庞站长，你挂的牌子写着今天收${quoteName}、开价 ${quote.price} 枚硬币，我手里有 ${game.coins} 枚硬币。咱们先聊聊行情，顺便听你吹两句顺风船的事。`;
  }
  if (id === 'fapiao') {
    return `发票，今天第 ${game.day} 天巡视完甲板没有？快把翅膀底下藏的宝贝亮出来给我瞧瞧。`;
  }
  return DRAFTS[id] || '';
}

function collectReplyGains(text) {
  const totals = { water: 0, scrap: 0, fish: 0, coins: 0, fame: 0 };
  const limits = { water: 2, scrap: 4, fish: 2, coins: 8, fame: 1 };
  for (const match of String(text || '').matchAll(/\[COOP:(water|scrap|fish|coins|fame):\+(\d{1,2})\]/gi)) {
    const kind = match[1].toLowerCase();
    totals[kind] += integer(match[2], 0, 0, 99);
  }
  for (const kind of Object.keys(totals)) totals[kind] = Math.min(totals[kind], limits[kind]);
  return totals;
}

function hasReplyGains(gains) {
  return gains.water + gains.scrap + gains.fish + gains.coins + gains.fame > 0;
}

function gainsLabel(gains) {
  const labels = { water: '淡水', scrap: '废料', fish: '鱼', coins: '硬币', fame: '口碑' };
  return Object.entries(gains)
    .filter(([, amount]) => amount > 0)
    .map(([kind, amount]) => `${labels[kind]} +${amount}`)
    .join('、');
}

export async function activate({ sdk: nyx, root }) {
  const state = {
    tab: 'today',
    game: normalizeGame(null),
    actionBusy: false,
    toast: '',
    toastKind: '',
    toastTimer: null,
    pendingScene: null,
    disposed: false,
  };
  const disposers = [];
  let mutationTail = Promise.resolve();

  function render() {
    if (state.disposed) return;
    const game = state.game;
    const sign = signFor(game.day);
    const activeOrders = game.orders.filter(order => !order.done).length;
    const max = maxEnergy(game);
    let body = '';
    if (state.tab === 'today') body = renderToday(game, sign);
    else if (state.tab === 'orders') body = renderOrders(game);
    else if (state.tab === 'backpack') body = renderBackpack(game);
    else if (state.tab === 'people') body = renderPeople(game);
    else if (state.tab === 'deck') body = renderDeck(game);
    else body = renderToday(game, sign);
    root.innerHTML = `
      <div class="coop">
        <header class="mast">
          <div class="brand">
            <div class="eyebrow">海上末日 · 第 ${game.day} 天</div>
            <h1>咸鱼供水社</h1>
          </div>
          <div class="mast-right">
            <div class="clock">${esc(sign.name)} · ${esc(sign.headline)}</div>
          </div>
        </header>
        <div class="stock" aria-label="供水社资源">
          <span class="chip">精力<strong>${game.energy}/${max}</strong></span>
          <span class="chip">淡水<strong>${game.water}</strong></span>
          <span class="chip">硬币<strong>${game.coins}</strong></span>
          <span class="chip">废料<strong>${game.scrap}</strong></span>
          <span class="chip">鱼<strong>${game.fish}</strong></span>
          <span class="chip">口碑<strong>${game.fame}</strong></span>
        </div>
        <nav class="tabs" role="tablist" aria-label="供水社经营页面">
          ${tabButton('today', '今日')}
          ${tabButton('orders', `订单${activeOrders ? ` ${activeOrders}` : ''}`)}
          ${tabButton('backpack', '背包')}
          ${tabButton('people', '街坊')}
          ${tabButton('deck', '甲板')}
        </nav>
        <main class="body">
          ${state.toast ? `<div class="notice ${state.toastKind === 'error' ? 'error' : ''}" role="status">${esc(state.toast)}</div>` : ''}
          ${state.pendingScene ? `
            <div class="notice error">
              <strong role="status">这笔经营已记账，对话还没发出。</strong>
              <div class="story-choices">
                <button class="action primary" data-act="retry-scene"${state.actionBusy ? ' disabled' : ''}>重试发送</button>
                <button class="action ghost" data-act="skip-scene"${state.actionBusy ? ' disabled' : ''}>跳过发送</button>
              </div>
            </div>` : ''}
          ${body}
        </main>
        <footer class="footer">
          <button class="action primary night" data-act="night"${disabled(false)}>
            <strong>打烊过夜 → 第 ${game.day + 1} 天</strong>
            <small>补满 ${max} 精力 · 刷新 3 单 · 已送 ${game.served} 单</small>
          </button>
        </footer>
      </div>
    `;
  }

  function disabled(condition) {
    return state.actionBusy || state.pendingScene || condition ? ' disabled' : '';
  }

  function tabButton(id, label) {
    const selected = state.tab === id;
    return `<button class="tab" role="tab" aria-selected="${selected}" data-act="tab" data-id="${id}">${esc(label)}</button>`;
  }

  function renderStoryEvent(game) {
    const event = storyFor(game);
    const resolved = storyResolution(game);
    if (resolved) {
      return `
        <article class="tile story-card story-resolved">
          <span class="tile-tag">已记账</span>
          <h3>${esc(event.title)}</h3>
          <p>${esc(event.text)}</p>
          <div class="story-memory">${esc(resolved.memory)}</div>
        </article>
      `;
    }
    return `
      <article class="tile story-card">
        <span class="tile-tag">今日插曲</span>
        <h3>${esc(event.title)}</h3>
        <p>${esc(event.text)}</p>
        <div class="story-choices">
          ${event.choices.map(option => {
            const available = storyOptionAvailable(game, option);
            const cost = storyEffectLabel(option.cost, option.costItems, -1);
            const gain = storyEffectLabel(option.gain, option.gainItems, 1);
            const relationship = Object.entries(option.relationship || {})
              .filter(([, amount]) => amount)
              .map(([id, amount]) => `${RELATION_NAMES[id]} ${amount > 0 ? '+' : ''}${amount}`)
              .join(' · ');
            const fallbackHint = [cost, gain, relationship].filter(Boolean).join(' · ') || '不改变库存，留下一个可继续聊的记忆';
            return `
              <button class="action story-choice" data-act="story" data-id="${esc(option.id)}"${disabled(!available)}>
                <strong>${esc(option.label)}</strong>
                <small>${esc(option.hint || fallbackHint)}${available ? '' : ' · 条件未满足'}</small>
              </button>
            `;
          }).join('')}
        </div>
      </article>
    `;
  }

  function renderToday(game, sign) {
    return `
      <section class="scene">
        <img src="${IMAGE('crew-lineup.png')}" alt="阿焊、小喇叭和庞站长在甲板商量今天的生意">
        <div class="scene-caption">阿焊管机器，小喇叭管吆喝，庞站长管把三分的生意说出十二分排场。</div>
      </section>
      <section class="chapter">
        <h2>${esc(sign.name)} · ${esc(sign.headline)}</h2>
        <p>${esc(sign.blurb)}</p>
      </section>
      ${renderStoryEvent(game)}
      <div class="actions">
        <button class="action primary" data-act="produce" data-id="water"${disabled(game.energy < 1)}>
          <strong>净一锅淡水</strong>
          <small>精力 -1 · 预计 +${expectedWater(game, sign)} 桶${equippedTool(game, 'pump') ? ' · 含手压泵' : ''}</small>
        </button>
        <button class="action" data-act="produce" data-id="fish"${disabled(game.energy < 1)}>
          <strong>甩竿钓鱼</strong>
          <small>精力 -1 · 预计 +${expectedFish(game, sign)} 条${equippedTool(game, 'rod') ? ' · 含伸缩鱼竿' : ''}</small>
        </button>
        <button class="action" data-act="produce" data-id="scrap"${disabled(game.energy < 1)}>
          <strong>水面打捞</strong>
          <small>精力 -1 · 预计 +${expectedScrap(game, sign)} 废料 · 常带材料${equippedTool(game, 'net') ? ' · 含加长抄网' : ''}</small>
        </button>
      </div>
      <details class="ledger">
        <summary>今日账本 · ${game.log.length} 条记录</summary>
        <ul>${game.log.map(item => `<li>${esc(item)}</li>`).join('')}</ul>
      </details>
    `;
  }

  function renderOrders(game) {
    const active = game.orders.filter(order => !order.done).length;
    const quote = makeMarketQuote(game);
    const quoteMaterial = MATERIALS[quote.materialId];
    const quoteCount = game.items[quote.materialId] || 0;
    const hasItemOrder = game.orders.some(order => !order.done && order.itemNeed);
    const allDoneNote = game.radioUsed
      ? '今日订单已清，小喇叭已收麦。'
      : game.energy < 1
        ? '今日订单已清，精力见底。'
        : '今日订单已清，可找小喇叭开麦招新单。';
    return `
      <section class="chapter">
        <h2>今天的送水单</h2>
        <p>${active ? `待送 ${active} 单${hasItemOrder ? ' · 含旧货单' : ''}` : allDoneNote}</p>
      </section>
      <article class="tile market-card">
        <span class="tile-tag">${game.marketUsed ? '今日已成交' : '每天只收 1 件'}</span>
        <h3>庞站长今日收购 · ${esc(quoteMaterial.name)}</h3>
        <p>“今天只收${esc(quoteMaterial.name)}，别拿别的糊弄我。”</p>
        <div class="cost">
          <span>收购价：硬币 ${quote.price}</span>
          <span>背包库存：${quoteCount}</span>
        </div>
        <div class="actions">
          <button class="action primary" data-act="market"${disabled(game.marketUsed || quoteCount < 1)}>
            <strong>${game.marketUsed ? '今天已经成交' : quoteCount < 1 ? `背包里没有${quoteMaterial.name}` : `卖 1 份 · 硬币 +${quote.price}`}</strong>
            <small>${game.marketUsed ? '明早换行情' : quoteCount < 1 ? '打捞或下潜获取' : `${quoteMaterial.name} -1`}</small>
          </button>
        </div>
      </article>
      <div class="tiles">
        ${game.orders.map(order => {
          const enough = game.water >= order.need;
          const itemNeed = order.itemNeed ? MATERIALS[order.itemNeed] : null;
          const hasItem = !itemNeed || (game.items[order.itemNeed] || 0) >= 1;
          const coinGain = order.coins + (itemNeed ? order.itemBonusCoins : 0);
          const fameGain = order.fame + (itemNeed ? order.itemBonusFame : 0);
          const needLabel = order.done
            ? '已送到'
            : itemNeed
              ? `淡水 ${order.need} + ${itemNeed.name} 1`
              : `需 ${order.need} 桶`;
          const missingLabel = order.done
            ? '已经结清'
            : !enough && !hasItem
              ? `淡水差 ${order.need - game.water} · 还缺 ${itemNeed.name}`
              : !enough
                ? `淡水还差 ${order.need - game.water} 桶`
                : !hasItem
                  ? `还缺 1 份${itemNeed.name}`
                  : itemNeed
                    ? '送水并捎带旧货'
                    : '送水上门';
          return `
            <article class="tile ${order.done ? 'order-done' : ''}">
              <span class="tile-tag">${esc(needLabel)}</span>
              <h3>${esc(order.customer)}</h3>
              <p>${esc(order.note)}</p>
              <div class="quote">${esc(order.quote)}</div>
              <div class="cost">
                <span>派送：淡水 ${order.need}${itemNeed ? `、${esc(itemNeed.name)} 1` : ''}</span>
                ${itemNeed ? `<span>旧货加成：硬币 +${order.itemBonusCoins}、口碑 +${order.itemBonusFame}</span>` : ''}
              </div>
              <div class="actions">
                <button class="action primary" data-act="serve" data-id="${esc(order.id)}"${disabled(order.done || !enough || !hasItem)}>
                  <strong>${esc(missingLabel)}</strong>
                  <small>${order.done ? '这一单已记进账本' : `硬币 +${coinGain} · 口碑 +${fameGain}`}</small>
                </button>
              </div>
            </article>
          `;
        }).join('')}
      </div>
    `;
  }

  function personShell(id, name, role, image, quote, actionsHtml) {
    return `
      <article class="tile">
        <div class="person">
          <img class="avatar" src="${IMAGE(image)}" alt="${esc(name)}">
          <div class="person-copy">
            <h3>${esc(name)}</h3>
            <p>${esc(role)}</p>
          </div>
        </div>
        <div class="quote">${esc(quote)}</div>
        <div class="actions">
          ${actionsHtml}
          <button class="action secondary" data-act="talk" data-id="${id}"${disabled(false)}>
            <strong>开聊</strong>
          </button>
          <button class="action ghost" data-act="draft" data-id="${id}"${disabled(false)}>
            <strong>填草稿</strong>
          </button>
        </div>
      </article>
    `;
  }

  function renderPeople(game) {
    const xiaomanReady = game.diveTicket > 0;
    const lampActive = equippedTool(game, 'lamp');
    const routeActions = DIVE_ROUTES.map(route => `
      <button class="action route" data-act="dive" data-id="${route.id}"${disabled(game.energy < 1)}>
        <strong>${esc(route.name)} · ${esc(route.tag)}</strong>
        <small>精力 -1 · 材料至少 1 件${lampActive ? '（头灯额外 +1）' : ''}</small>
        <small>${esc(route.reward)}</small>
      </button>
    `).join('');
    const xiaomanAction = xiaomanReady
      ? routeActions
      : `<button class="action primary" data-act="person" data-id="meal"${disabled(game.fish < 1)}>
          <strong>请小满吃鱼饭</strong>
          <small>${game.fish < 1 ? '先去钓一条鱼' : '鱼 -1 · 换来一趟下潜机会'}</small>
        </button>`;
    return `
      <section class="chapter">
        <h2>甲板上的街坊</h2>
      </section>
      <div class="tiles">
        ${personShell(
          'ahan',
          '阿焊',
          '修船师傅 · 净水器第 ' + game.purifier + ' 档',
          'char_ahan.webp',
          `“机器还能响就别嫌它丑。再攒点废料，我把净水器拆开重焊。”`,
          `<button class="action primary" data-act="tab" data-id="backpack"><strong>去背包做工具</strong><small>四张图纸与三个装备槽</small></button>`,
        )}
        ${personShell(
          'xiaoman',
          '杜小满',
          '前商场救生员 · 水下带货员',
          'char_xiaoman.webp',
          xiaomanReady
            ? '“家电层都是旧电器，生活层多瓶瓶罐罐。你指个方向，我现在就下去。”'
            : game.fish > 0
              ? '“锅里那条鱼不错。先吃口热的，我才好替你多兜两趟。”'
              : '“空着肚子潜水容易把废铁看成烤鱼。先去钓一条吧。”',
          xiaomanAction,
        )}
        ${personShell(
          'xiaolaba',
          '小喇叭',
          '广播船主播 · 招客与跑货',
          'char_xiaolaba.webp',
          game.radioUsed
            ? '“今天的麦都让我说出火星子了。明早换副新电池，再替你把街坊全喊来。”'
            : game.energy > 0
              ? `“电台还有空档。我念一段，保准给你招来一桌肯排队的客人。”`
              : '“信号在，嗓子也在。可你今天累得连广告词都接不住，先睡吧。”',
          `<button class="action primary" data-act="person" data-id="advertise"${disabled(game.energy < 1 || game.radioUsed)}>
            <strong>${game.radioUsed ? '今天已经开过麦' : '开麦招一桌客'}</strong>
            <small>${game.radioUsed ? '明天可再播一次' : `精力 -1 · 获得 1 张广播订单`}</small>
          </button>`,
        )}
        ${personShell(
          'pang',
          '庞站长',
          '对门供水站 · 顺风船与零件贩',
          'char_pang.webp',
          game.pangUsed
            ? '“货给你了，别盯着我那两只空桶看。那叫包装。”'
            : game.coins >= 3
              ? '“三枚硬币，换一筐能用的零件。这个价我只对同行说一次，当然明天也能再说。”'
              : '“想换货？先赚几枚硬币。我的船不赊账，账本倒是可以翻得慢一点。”',
          `<button class="action primary" data-act="person" data-id="trade"${disabled(game.coins < 3 || game.pangUsed)}>
            <strong>${game.pangUsed ? '今天换完了' : '换一筐废料'}</strong>
            <small>${game.pangUsed ? '明天顺风船再来' : '硬币 -3 · 废料 +4'}</small>
          </button>`,
        )}
        ${personShell(
          'fapiao',
          '发票',
          '大白鹅 · 甲板巡视员',
          'char_fapiao.webp',
          game.gooseUsed
            ? '“嘎。”发票把空瓶盖排成一行，坚持说这是今日盘点。'
            : '“嘎嘎。”发票用嘴敲了敲船舷，翅膀底下露出半个玻璃瓶口。',
          `<button class="action primary" data-act="person" data-id="goose"${disabled(game.gooseUsed)}>
            <strong>${game.gooseUsed ? '发票巡视完了' : '摸一把发票'}</strong>
            <small>${game.gooseUsed ? '明天再查它的私房钱' : '免费 · 硬币 +1，偶尔叼回材料'}</small>
          </button>`,
        )}
      </div>
    `;
  }

  function renderUpgrade(game, kind, description) {
    const level = game[kind];
    const cost = upgradeCost(kind, level);
    const affordable = game.coins >= cost.coins && game.scrap >= cost.scrap;
    return `
      <article class="tile">
        <span class="tile-tag">第 ${level} 档</span>
        <h3>${esc(upgradeName(kind))}</h3>
        <p>${esc(description)}</p>
        <div class="cost">
          <span>下一档：硬币 ${cost.coins}</span>
          <span>废料 ${cost.scrap}</span>
        </div>
        <div class="actions">
          <button class="action primary" data-act="upgrade" data-id="${kind}"${disabled(!affordable)}>
            <strong>${affordable ? '让阿焊升级' : '材料还没攒齐'}</strong>
            <small>${game.coins < cost.coins ? `硬币还差 ${cost.coins - game.coins}` : game.scrap < cost.scrap ? `废料还差 ${cost.scrap - game.scrap}` : `升到第 ${level + 1} 档`}</small>
          </button>
        </div>
      </article>
    `;
  }

  function renderToolCard(game, toolId) {
    const tool = TOOLS[toolId];
    const owned = hasTool(game, toolId);
    const equipped = game.equipped[tool.slot] === toolId;
    const currentId = game.equipped[tool.slot];
    const unlocked = game.fame >= tool.fameRequired;
    const missing = [];
    if (game.scrap < tool.cost.scrap) missing.push(`废料差 ${tool.cost.scrap - game.scrap}`);
    for (const [id, amount] of Object.entries(tool.cost.items || {})) {
      const lacking = amount - (game.items[id] || 0);
      if (lacking > 0) missing.push(`${MATERIALS[id].name}差 ${lacking}`);
    }
    const affordable = unlocked && missing.length === 0;
    const costParts = [`废料 ${tool.cost.scrap}`];
    for (const [id, amount] of Object.entries(tool.cost.items || {})) {
      costParts.push(`${MATERIALS[id].name} ${amount}`);
    }
    const tag = `${toolSlotName(tool)}${owned ? equipped ? ' · 已装' : ' · 已拥有' : ''}`;
    let action = '';
    if (owned) {
      action = `
        <button class="action ${equipped ? '' : 'primary'}" data-act="tool" data-id="${toolId}"${disabled(false)}>
          <strong>${equipped ? '卸下' : '换上'}</strong>
          <small>${equipped ? '效果立即停用，工具留在架上' : currentId ? `会替下${TOOLS[currentId].name}` : `装进${toolSlotName(tool)}`}</small>
        </button>
      `;
    } else {
      const actionLabel = !unlocked
        ? '尚未解锁'
        : affordable
          ? '让阿焊制作'
          : '材料还没齐';
      const actionHint = !unlocked
        ? `口碑还差 ${tool.fameRequired - game.fame} 点`
        : affordable
          ? currentId
            ? `做好后放在工具架，可替下${TOOLS[currentId].name}`
            : `做好后自动装进${toolSlotName(tool)}`
          : missing.join(' · ');
      action = `
        <button class="action primary" data-act="craft" data-id="${toolId}"${disabled(!affordable)}>
          <strong>${actionLabel}</strong>
          <small>${esc(actionHint)}</small>
        </button>
      `;
    }
    return `
      <article class="tile ${owned ? 'tool-owned' : ''}">
        <span class="tile-tag">${esc(tag)}</span>
        <h3>${esc(tool.name)}</h3>
        <p>${esc(tool.effect)}。</p>
        <div class="cost">
          <span>配方：${esc(costParts.join('、'))}</span>
          <span>${tool.fameRequired > 0 ? `口碑 ${tool.fameRequired} 解锁` : '初始配方'}</span>
        </div>
        <div class="actions">${action}</div>
      </article>
    `;
  }

  function renderBackpack(game) {
    const ownedTools = Object.keys(TOOLS).filter(id => hasTool(game, id));
    const slotCards = TOOL_SLOTS.map(slot => {
      const toolId = game.equipped[slot.id];
      const tool = toolId ? TOOLS[toolId] : null;
      return `
        <article class="slot ${tool ? '' : 'slot-empty'}">
          <div class="slot-label">${esc(slot.name)}</div>
          <strong class="slot-name">${tool ? esc(tool.name) : '空槽'}</strong>
          <small>${tool ? esc(tool.effect) : '去工作台制作并装上'}</small>
        </article>
      `;
    }).join('');
    const materialCards = MATERIAL_IDS.map(id => {
      const material = MATERIALS[id];
      const count = game.items[id] || 0;
      return `
        <article class="tile material ${count > 0 ? '' : 'material-empty'}">
          <span class="tile-tag">库存 ${count}</span>
          <div class="material-head">
            <span class="material-mark" aria-hidden="true">${esc(material.mark)}</span>
            <div>
              <h3>${esc(material.name)}</h3>
              <p class="material-source">${esc(material.source)}</p>
            </div>
          </div>
          <p>${esc(material.desc)}</p>
          <div class="cost"><span>用途：${esc(material.use)}</span></div>
        </article>
      `;
    }).join('');
    return `
      <section class="chapter">
        <h2>随身装备</h2>
      </section>
      <div class="equipment-grid" aria-label="当前随身装备">${slotCards}</div>
      <section class="chapter">
        <h2>船舱材料</h2>
      </section>
      <div class="tiles">${materialCards}</div>
      <section class="chapter">
        <h2>阿焊的工作台 · ${ownedTools.length}/${Object.keys(TOOLS).length}</h2>
      </section>
      <div class="tiles">
        ${Object.keys(TOOLS).map(id => renderToolCard(game, id)).join('')}
      </div>
    `;
  }

  function renderDeck(game) {
    return `
      <section class="chapter">
        <h2>越拼越大的火锅桌</h2>
      </section>
      <div class="tiles">
        ${renderUpgrade(
          game,
          'purifier',
          `每净一次水产出 ${2 + game.purifier} 桶；下一档每次再多 1 桶。`,
        )}
        ${renderUpgrade(
          game,
          'radio',
          `广播单当前卖 ${2 + Math.min(4, Math.floor((game.radio - 1) / 2))} 桶，基础报酬随档位提高。`,
        )}
        ${renderUpgrade(
          game,
          'deck',
          `每次水面打捞产出 ${2 + game.deck} 份废料；甲板每升两档，第二天精力上限 +1。`,
        )}
      </div>
    `;
  }

  function showToast(message, kind = '') {
    if (state.disposed) return;
    state.toast = message;
    state.toastKind = kind;
    clearTimeout(state.toastTimer);
    render();
    state.toastTimer = setTimeout(() => {
      if (state.disposed) return;
      state.toast = '';
      state.toastKind = '';
      render();
    }, 2600);
  }

  function enqueueCommit(mutator) {
    const task = mutationTail.then(async () => {
      if (state.disposed) return null;
      let nextGame = null;
      await nyx.variables.updateVariablesWith('chat', current => {
        const game = normalizeGame(storedGame(current));
        const updated = mutator(game, current);
        if (updated === null) return current;
        nextGame = normalizeGame(updated);
        return { ...current, [STATE_KEY]: JSON.stringify(nextGame) };
      });
      if (!state.disposed && nextGame) state.game = nextGame;
      return nextGame;
    });
    mutationTail = task.catch(() => {});
    return task;
  }

  async function refresh() {
    if (state.disposed) return;
    try {
      const scope = await nyx.variables.readScope('chat');
      if (!state.disposed) state.game = normalizeGame(storedGame(scope));
    } catch (_) {}
    render();
  }

  async function sendSceneToChat(sceneText) {
    const trimmed = String(sceneText || '').trim();
    if (!trimmed || state.disposed) return false;
    try {
      const snapshot = await nyx.conversation.snapshot();
      if (state.disposed) return false;
      if (snapshot?.context?.generation?.busy === true) {
        showToast('AI 正在回复，请稍后再试。', 'error');
        return false;
      }
      await nyx.chat.sendMessage(trimmed);
      showToast('已发送给 AI。');
      return true;
    } catch (error) {
      const reason = String(error?.code || error?.message || '');
      if (reason.includes('busy')) {
        showToast('AI 正在回复，请稍后再试。', 'error');
      } else {
        showToast('发送失败，请重试。', 'error');
      }
      return false;
    }
  }

  async function runAction(mutator, fallback) {
    if (state.disposed || state.actionBusy || state.pendingScene) return;
    state.actionBusy = true;
    render();
    let outcome = null;
    try {
      await enqueueCommit(game => {
        const result = mutator(game);
        if (result && typeof result === 'object') {
          outcome = result;
        } else {
          const text = typeof result === 'string' && result ? result : fallback;
          outcome = { toast: text, summary: text, sceneLabel: '', sceneText: '', autoSend: false };
        }
        if (outcome.summary) {
          game.lastAction = textValue(outcome.summary, '', 260);
        }
        return game;
      });
      if (!state.disposed && outcome) {
        if (outcome.sceneText) {
          const sent = await sendSceneToChat(outcome.sceneText);
          if (!sent && !state.disposed) state.pendingScene = outcome.sceneText;
        } else {
          showToast(outcome.toast || fallback);
        }
      }
    } catch (error) {
      if (!state.disposed) {
        showToast(error && error.coop ? error.message : '这次没能记进账本，再点一次。', 'error');
      }
    } finally {
      state.actionBusy = false;
      if (!state.disposed) render();
    }
  }

  async function writeDraft(text) {
    if (state.disposed || state.actionBusy) return;
    state.actionBusy = true;
    render();
    try {
      const snapshot = await nyx.conversation.snapshot();
      if (snapshot?.context?.generation?.busy === true) {
        showToast('正在生成回复，等它说完再递话。', 'error');
        return;
      }
      const existing = snapshot?.context?.composer?.text;
      if (typeof existing === 'string' && existing.trim()) {
        showToast('输入框里已有内容，先发完或清空再来。', 'error');
        return;
      }
      await nyx.chat.setDraft(text);
      showToast('已放进输入框，可以接着改，确认后再发送。');
    } catch (_) {
      showToast('没能写入输入框，可以直接在聊天框里说。', 'error');
    } finally {
      state.actionBusy = false;
      if (!state.disposed) render();
    }
  }

  function promptNote() {
    const game = state.game;
    const sign = signFor(game.day);
    const story = storyFor(game);
    const storyResult = storyResolution(game);
    const active = game.orders
      .filter(order => !order.done)
      .map(order => {
        const material = order.itemNeed ? MATERIALS[order.itemNeed] : null;
        const reward = order.coins + (material ? order.itemBonusCoins : 0);
        return `${order.customer}需${order.need}桶${material ? `＋${material.name}1件` : ''}/酬${reward}币`;
      });
    const done = game.orders.filter(order => order.done).map(order => order.customer);
    const materials = MATERIAL_IDS.map(id => `${MATERIALS[id].name}${game.items[id] || 0}`).join('、');
    const ownedTools = Object.keys(TOOLS).filter(id => hasTool(game, id)).map(id => TOOLS[id].name);
    const equipped = TOOL_SLOTS.map(slot => {
      const toolId = game.equipped[slot.id];
      return `${slot.name}${toolId ? TOOLS[toolId].name : '空'}`;
    }).join('、');
    const quote = makeMarketQuote(game);
    const quoteName = MATERIALS[quote.materialId].name;
    const relations = RELATION_IDS
      .map(id => `${RELATION_NAMES[id]}${game.relations[id] || 0}`)
      .join('、');
    const memories = game.storyLog
      .slice(-4)
      .map(item => `第${item.day}天${item.title}：${item.memory}`)
      .join('；');
    const interactions = [
      game.diveTicket ? '小满已吃鱼饭，等选家电层或生活层下潜' : '',
      game.radioUsed ? '今日已开麦' : '',
      game.pangUsed ? '今日已向站长换货' : '',
      game.gooseUsed ? '今日已摸发票' : '',
      game.marketUsed ? '今日已向站长卖货' : '',
    ].filter(Boolean);
    return [
      '【咸鱼供水社经营状态｜系统同步，正文不要照抄】',
      `第${game.day}天 · ${sign.name}（${sign.headline}）｜精力 ${game.energy}/${maxEnergy(game)}｜淡水 ${game.water}｜硬币 ${game.coins}｜废料 ${game.scrap}｜鱼 ${game.fish}｜口碑 ${game.fame}`,
      `设备：净化器第${game.purifier}档、广播第${game.radio}档、甲板第${game.deck}档｜累计送水 ${game.served} 单`,
      `背包：${materials}｜工具：${equipped}｜已拥有工具：${ownedTools.length ? ownedTools.join('、') : '无'}`,
      `今日收购：庞站长只收${quoteName}，每件${quote.price}币（${game.marketUsed ? '今日已成交' : '今日未成交'}）`,
      `待送订单：${active.length ? active.join('；') : '无'}｜已送：${done.length ? done.join('、') : '暂无'}｜今日街坊：${interactions.length ? interactions.join('、') : '尚未搭把手'}`,
      `今日插曲：${story.title}｜${storyResult ? `已选择：${storyResult.memory}` : `尚未选择：${story.text}`}`,
      `人物账：${relations}｜最近记忆：${memories || '暂无'}`,
      ...(game.lastAction ? [`刚刚在面板完成的动作：${game.lastAction}`] : []),
      '经营基调：这是一门没有结局的长期生意，只演眼前这一天的交货、讲价、修理、吃饭、天气与人情。不要写终局对峙、揭发、证据链、最终裁决、停业或强制落幕；玩家若追问以后，就把话落到下一单、下一顿或明天照常开张。',
      '账本规则：面板里的资源、背包材料、工具、装备、订单和收购行情都是已结算事实。不要自行增减物资、凭空生成或扣掉背包材料、推进日期、完成订单、解锁工具或重演已经完成的经营动作；玩家只说到打算时，让人物先准备或解释缺什么。',
      '插曲规则：今日插曲的选择和最近记忆是已发生事实。聊天中让相关人物记得玩家如何处理过这件事，允许他们因此更亲近、计较、打趣或提出新的小请求；不要把未选择的选项当成发生过。',
      '回复格式：只写自然的故事与人物对白，紧接玩家刚刚完成的动作或说的话往下演，不要输出任何指令标签、状态栏、数值清单或固定选项。',
    ].join('\n');
  }

  async function processReplyTags(text, messageId) {
    const gains = collectReplyGains(text);
    if (!hasReplyGains(gains) || state.disposed) return;
    const stamp = `${messageId || 'reply'}:${hashNumber(text)}`;
    try {
      const result = await enqueueCommit(game => {
        if (game.seenTags.includes(stamp)) return null;
        game.water += gains.water;
        game.scrap += gains.scrap;
        game.fish += gains.fish;
        game.coins += gains.coins;
        game.fame += gains.fame;
        game.seenTags = [...game.seenTags, stamp].slice(-24);
        pushLog(game, `聊天里添了一笔小进项：${gainsLabel(gains)}。`);
        return game;
      });
      if (result && !state.disposed) showToast(`聊天里添了一笔：${gainsLabel(gains)}。`);
    } catch (_) {}
  }

  const onClick = async event => {
    const element = event.target.closest('[data-act]');
    if (!element || element.disabled || state.disposed) return;
    const action = element.dataset.act;
    const id = element.dataset.id || '';
    if (action === 'tab') {
      if (['today', 'orders', 'backpack', 'people', 'deck'].includes(id)) {
        state.tab = id;
        render();
      }
      return;
    }
    if (action === 'retry-scene') {
      if (state.actionBusy || !state.pendingScene) return;
      const pending = state.pendingScene;
      state.actionBusy = true;
      render();
      try {
        if (await sendSceneToChat(pending)) state.pendingScene = null;
      } finally {
        state.actionBusy = false;
        if (!state.disposed) render();
      }
      return;
    }
    if (action === 'skip-scene') {
      if (state.actionBusy || !state.pendingScene) return;
      state.pendingScene = null;
      showToast('已跳过这次对话发送；经营记录保留。');
      return;
    }
    if (action === 'talk') {
      if (state.actionBusy) return;
      const text = buildPersonTalk(state.game, id);
      if (!text) return;
      state.actionBusy = true;
      render();
      try {
        await sendSceneToChat(text);
      } finally {
        state.actionBusy = false;
        if (!state.disposed) render();
      }
      return;
    }
    if (action === 'draft') {
      const text = buildPersonTalk(state.game, id) || DRAFTS[id];
      if (text) await writeDraft(text);
      return;
    }
    if (action === 'produce') {
      if (id === 'water') await runAction(produceWater, '净水完成。');
      else if (id === 'fish') await runAction(catchFish, '钓鱼完成。');
      else if (id === 'scrap') await runAction(salvageScrap, '打捞完成。');
      return;
    }
    if (action === 'story') {
      await runAction(game => resolveStory(game, id), '今日插曲已经记账。');
      return;
    }
    if (action === 'serve') {
      await runAction(game => serveOrder(game, id), '送水完成。');
      return;
    }
    if (action === 'person') {
      if (id === 'meal') await runAction(feedXiaoman, '小满已经准备好。');
      else if (id === 'advertise') await runAction(advertise, '广告播完了。');
      else if (id === 'trade') await runAction(tradeScrap, '换货完成。');
      else if (id === 'goose') await runAction(petGoose, '发票巡视完毕。');
      return;
    }
    if (action === 'dive') {
      const routeId = id;
      await runAction(game => dive(game, routeId), '下潜完成。');
      return;
    }
    if (action === 'craft') {
      const toolId = id;
      await runAction(game => craftTool(game, toolId), '工具做好了。');
      return;
    }
    if (action === 'tool') {
      const toolId = id;
      await runAction(game => toggleTool(game, toolId), '装备已更新。');
      return;
    }
    if (action === 'market') {
      await runAction(sellMarketItem, '旧货卖出去了。');
      return;
    }
    if (action === 'upgrade') {
      const kind = id;
      await runAction(game => upgrade(game, kind), '改造完成。');
      return;
    }
    if (action === 'night') {
      await runAction(closeDay, '新的一天开张了。');
    }
  };
  root.addEventListener('click', onClick);

  const resetBodyScroll = event => {
    if (event?.type !== 'interactive_panel_opened') return;
    const reset = () => {
      if (state.disposed) return;
      const body = root.querySelector('.body');
      if (body) body.scrollTop = 0;
    };
    if (typeof globalThis.requestAnimationFrame === 'function') {
      globalThis.requestAnimationFrame(reset);
    } else {
      reset();
    }
  };
  const stopSurfaceEvents = typeof nyx.onEvent === 'function'
    ? nyx.onEvent(resetBodyScroll)
    : null;

  try {
    const registerPrompt = nyx.extensions.registerPromptProcessor
      || (value => nyx.extensions.register('promptProcessor', value));
    disposers.push(await registerPrompt({
      id: 'saltwater-coop-ledger',
      priority: 10,
      callback: ({ fragments }) => {
        if (state.disposed) return fragments;
        return [...fragments, promptNote()];
      },
    }));
  } catch (_) {}

  try {
    const registerReply = nyx.extensions.registerReplyProcessor
      || (value => nyx.extensions.register('replyProcessor', value));
    disposers.push(await registerReply({
      id: 'saltwater-coop-tags',
      priority: 10,
      callback: async context => {
        await processReplyTags(context?.text || '', context?.messageId || '');
      },
    }));
  } catch (_) {}

  try {
    const stopListening = await nyx.events.subscribe('chat.reply.completed', {}, () => {
      refresh().catch(() => {});
    });
    disposers.push({ dispose: stopListening });
  } catch (_) {}

  const onPageHide = () => {
    state.disposed = true;
  };
  globalThis.addEventListener?.('pagehide', onPageHide, { once: true });

  await refresh();

  return async () => {
    state.disposed = true;
    clearTimeout(state.toastTimer);
    stopSurfaceEvents?.();
    root.removeEventListener('click', onClick);
    globalThis.removeEventListener?.('pagehide', onPageHide);
    for (const disposer of disposers) {
      try {
        if (typeof disposer === 'function') await disposer();
        else if (disposer && typeof disposer.dispose === 'function') await disposer.dispose();
      } catch (_) {}
    }
  };
}
