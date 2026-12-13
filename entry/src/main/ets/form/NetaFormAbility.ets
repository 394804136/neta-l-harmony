/**
 * 服务卡片入口（FormExtensionAbility）
 *
 * 「单一快照」原则（2026-10-28 19:2x 起）
 * ────────────────────────────────────────────────────────────
 * 卡片上原本有两个写者：App 的 pushToForms() 和本扩展（onUpdateForm / onFormEvent）。
 * 两边各读各的跨进程偏好缓存 → 桌面上出现「大卡已解锁、小卡还锁着」「大卡点卡片登录、
 * 小卡已连接」这种不同步。扩展是独立进程，它的 preferences 是**进程内快照**，
 * App 之后写的新值它看不见；而为"刷新鲜"去清缓存又会撞上加载竞态（token 读成空串）。
 *
 * 现在只认一份数据：App 每次推送时把卡片要用的**全部字段**打包成一个 JSON 写进 `cardSnap`
 * 这一个键（一次 flush = 原子写）。本扩展所有推送都从它派生；读之前会轮询到能解析为止。
 * 另外：
 *   ① 卡片按钮下发成功后，扩展把新锁态写回 cardSnap 并**推给所有卡片**（不再只推被点的那张）
 *   ② onUpdateForm（系统定时唤起）按 cardSnap 重画，卡片能自愈
 *   ③ App 侧推送仍是权威，且它推之前先 Store.refresh()，能看到扩展写的锁态
 */
import { FormExtensionAbility, formBindingData, formInfo, formProvider } from '@kit.FormKit';
import { preferences } from '@kit.ArkData';
import { Want } from '@kit.AbilityKit';
import { common } from '@kit.AbilityKit';
import { Provision } from '../core/Provision';
import { postForm, ApiResp } from '../core/Api';
import { fileIo as fs } from '@kit.CoreFileKit';

const PREF_NAME = 'neta_l';
const SNAP_KEY = 'cardSnap';

/** 推给卡片 UI 的绑定数据 */
interface CardData {
  title: string;
  status: string;
  ok: string;
  lockOn: string;
  trunkOn: string;
  soc: string;
  range: string;
  link: string;
  fuel: string;
  evRange: string;
  oilRange: string;
  /** 这张卡片自己的尺寸：'2*2' / '2*4'…，卡片按它切换宽/窄布局 */
  dim: string;
  /** 上次刷新时间 HH:MM */
  upd: string;
}

/** 偏好里那份卡片快照（App 写，扩展也写） */
interface CardSnap {
  title: string;
  status: string;
  ok: string;
  lockOn: string;
  trunkOn: string;
  soc: string;
  fuel: string;
  evRange: string;
  oilRange: string;
  range: string;
  link: string;
  upd: string;
  /** '1' = App 已登录 */
  logged: string;
  /** 下发指令用的 token（与 'token' 同值，放进快照可避开单键读取的竞态） */
  tk: string;
  /** 每次写 +1，排查用 */
  rev: number;
  /** 写入时刻（epoch ms）：本进程缓存会停在旧值，用它判断读到的是不是旧快照 */
  snapAt: number;
  /** '1' = 本机有数字钥匙（蓝牙通道可用，与云端 token 无关） */
  keyOk: string;
}

/** 卡片按钮发来的消息体 */
interface CardCmd {
  op: string;
  at: number;
}

interface CardMsg {
  op: string;
}

// ArkTS 规范：不要用 object 当通用上下文类型，显式写成 Context
function prefs(ctx: common.Context): preferences.Preferences {
  return preferences.getPreferencesSync(ctx, { name: PREF_NAME });
}

function str(p: preferences.Preferences, key: string, def: string): string {
  return p.getSync(key, def) as string;
}

function formIdOf(want: Want): string {
  const params = want.parameters;
  if (params === undefined) {
    return '';
  }
  const v = params[formInfo.FormParam.IDENTITY_KEY];
  return v === undefined ? '' : String(v);
}

/** 卡片尺寸枚举（formInfo.FormDimension）→ '2*2' 这种字符串 */
function dimName(dim: number): string {
  if (dim === 1) {
    return '1*2';
  }
  if (dim === 2) {
    return '2*2';
  }
  if (dim === 3) {
    return '2*4';
  }
  if (dim === 4) {
    return '4*4';
  }
  if (dim === 6) {
    return '1*1';
  }
  if (dim === 7) {
    return '6*4';
  }
  return '';
}

function nowHm(): string {
  const d = new Date();
  const h = d.getHours();
  const m = d.getMinutes();
  return (h < 10 ? '0' + h : '' + h) + ':' + (m < 10 ? '0' + m : '' + m);
}

/** 解析快照；没写过 / 读到的还是半加载状态（字段缺）→ null */
function parseSnap(p: preferences.Preferences): CardSnap | null {
  try {
    const s = str(p, SNAP_KEY, '');
    if (s.length === 0) {
      return null;
    }
    const o = JSON.parse(s) as CardSnap;
    if (o === null || o.status === undefined || o.rev === undefined) {
      return null;
    }
    return o;
  } catch (e) {
    return null;
  }
}

/** 旧键兜底：快照没写成功时至少还能显示车况 */
function legacySnap(p: preferences.Preferences | null): CardSnap | null {
  if (p === null) {
    return null;
  }
  try {
    const tk = str(p, 'token', '');
    return {
      title: str(p, 'carTitle', '哪吒 L'),
      status: str(p, 'cardStatus', ''),
      ok: str(p, 'cardOk', ''),
      lockOn: str(p, 'cardLockOpen', '0'),
      trunkOn: str(p, 'cardTrunkOpen', '0'),
      soc: str(p, 'lastSoc', ''),
      fuel: str(p, 'lastFuel', ''),
      evRange: str(p, 'lastRangeEv', ''),
      oilRange: str(p, 'lastRangeOil', ''),
      range: str(p, 'lastRangeTotal', ''),
      link: str(p, 'cardLink', 'off'),
      upd: str(p, 'cardUpd', ''),
      logged: tk.length > 0 ? '1' : '0',
      tk: tk,
      rev: 0,
      snapAt: 0,
      keyOk: str(p, 'keyData', '').length > 0 ? '1' : '0'
    };
  } catch (e) {
    return null;
  }
}

/** 快照 → 卡片绑定数据（未登录时不装样子） */
function snapToData(s: CardSnap | null, dim: string): CardData {
  if (s === null) {
    return {
      title: '哪吒 L', status: '点卡片登录', ok: '0', lockOn: '0', trunkOn: '0',
      soc: '', range: '', link: 'off', fuel: '', evRange: '', oilRange: '', dim: dim, upd: ''
    };
  }
  // 有数字钥匙就能蓝牙控车（与云端 token 无关）；token 只决定能不能走云端
  const usable = s.logged === '1' || s.keyOk === '1';
  const logged = usable;
  let status = s.status;
  let ok = s.ok;
  // ★【2026-10-28 20:1x】快照超过 2 分钟没更新 = App 没在推（被挂起/退出/蓝牙断了）。
  // 这时卡片不能再挂着「已连接 -46dBm」那个旧读数。
  // 【2026-11-19 23:1x 用户反馈】原来写「离线」有歧义 —— 用户以为是车或云端离线，
  // 其实是「App 没在推数据」。改成「App 未同步 · HH:MM」，并在 App 打开时强制补推一次。
  // 依据：App 在跑时蓝牙在线每 15 秒、离线每 2 秒都会刷新快照，snapAt 不会停 2 分钟。
  const ageMs = s.snapAt > 0 ? (Date.now() - s.snapAt) : 0;
  if (s.snapAt > 0 && ageMs > 2 * 60 * 1000) {
    // 【b6082】不再写「App 未同步」：车一天里大半时间下电，这个提示半年都在，等于噪音。
    //   改成「已闭锁 · 数据 17:26」——锁态和时刻都是快照里真实存过的值，
    //   时刻本身就在说"这是几点钟的状态"，用户自己一眼判断新旧。
    const st = s.lockOn === '1' ? '已闭锁' : (s.lockOn === '0' ? '已解锁' : '');
    const tail = s.upd.length > 0 ? (' · 数据 ' + s.upd) : ' · 数据已旧';
    status = (st.length > 0 ? st : '车况') + tail;
    ok = '0';
  }
  if (!logged) {
    status = '点卡片登录';
    ok = '0';
  } else {
    if (status.length === 0) {
      status = '打开 App 同步车况';
    }
    if (ok.length === 0) {
      ok = '2';
    }
  }
  return {
    title: s.title.length > 0 ? s.title : '哪吒 L',
    status: status,
    ok: ok,
    lockOn: s.lockOn,
    trunkOn: s.trunkOn,
    soc: s.soc,
    range: s.range,
    link: s.link,
    fuel: s.fuel,
    evRange: s.evRange,
    oilRange: s.oilRange,
    dim: dim,
    upd: s.upd
  };
}

/**
 * 【b6083】云端兜底：App 被冻结后快照就停在那一刻，而云端的车况是车端最后一次上报的、
 * 只要车机睡了云端也照样能给（值旧，但带 reportTime）。卡片扩展自己取一次，
 * 把电量/续航/油量换成云端值，状态行写「云端 · 数据时刻」，别让人看几小时前的小时数。
 */
const PATH_VS_V1: string = '/pivot/veh-status/vehicle-status-control/1.0/getAppVehicleData';
const PATH_VS_V2: string = '/pivot/veh-status/vehicle-status-control/1.0/getAppVehicleV2Data';

interface CloudCard {
  soc: string;
  fuel: string;
  evRange: string;
  oilRange: string;
  range: string;
  hm: string;
}

/** 云端车况 JSON 里任意层级找字段（车锁/续航在第三层，最多 5 层，与 App 侧同口径） */
function deepFind(node: Record<string, Object>, key: string, depth: number): string {
  if (depth > 5) {
    return '';
  }
  const ks = Object.keys(node);
  for (let i = 0; i < ks.length; i++) {
    if (ks[i] === key) {
      const v = node[ks[i]];
      if (v !== undefined && v !== null) {
        return String(v);
      }
    }
  }
  for (let i = 0; i < ks.length; i++) {
    const v = node[ks[i]];
    let gs = '';
    try {
      gs = JSON.stringify(v);
    } catch (e) {
      gs = '';
    }
    if (gs.indexOf('{') < 0) {
      continue;
    }
    try {
      const sub = JSON.parse(gs) as Record<string, Object>;
      const hit = deepFind(sub, key, depth + 1);
      if (hit.length > 0) {
        return hit;
      }
    } catch (e) {
      // 不是对象，跳过
    }
  }
  return '';
}

function pickKey(json: Record<string, Object>, keys: string[]): string {
  for (let i = 0; i < keys.length; i++) {
    const v = deepFind(json, keys[i], 0);
    if (v.length > 0 && v !== '0') {
      return v;
    }
  }
  return '';
}

/** 里程类 raw → km（官方 initElectricAndGas：/10，<10 或 ≥65534 视为无效） */
function rawMile(json: Record<string, Object>, keys: string[]): string {
  const raw = pickKey(json, keys);
  if (raw.length === 0) {
    return '';
  }
  const n = Number(raw);
  if (isNaN(n) || n < 10 || n >= 65534) {
    return '';
  }
  return (n / 10).toFixed(0);
}

function hhmmOf(ms: number): string {
  const d = new Date(ms);
  const h = d.getHours();
  const m = d.getMinutes();
  return (h < 10 ? '0' : '') + String(h) + ':' + (m < 10 ? '0' : '') + String(m);
}

async function fetchCloudCard(p: preferences.Preferences): Promise<CloudCard | null> {
  const token = str(p, 'token', '');
  const vin = str(p, 'vin', '');
  const serial = str(p, 'serialNo', '');
  if (token.length === 0 || vin.length === 0 || serial.length === 0) {
    return null;
  }
  let r: ApiResp | null = null;
  try {
    r = await postForm(PATH_VS_V2, [['types', '0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20'],
      ['vin', vin]], serial, token, 3000, 4000);
    if (!r.ok) {
      r = await postForm(PATH_VS_V1, [['types', '0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15'], ['vin', vin]],
        serial, token, 3000, 4000);
    }
  } catch (e) {
    return null;
  }
  if (r === null || !r.ok || r.data.length === 0) {
    return null;
  }
  let root: Record<string, Object>;
  try {
    root = JSON.parse(r.data) as Record<string, Object>;
  } catch (e) {
    return null;
  }
  const socRaw = pickKey(root, ['soc', 'batterySoc', 'batElectricity']);
  const socN = Number(socRaw);
  const fuelRaw = pickKey(root, ['estimateFuelPercent', 'fuelPercent', 'oilPercent', 'fuelLevelPercent']);
  const fuelN = Number(fuelRaw);
  const ev = rawMile(root, ['powerResidueMileage', 'enduranceMileage', 'batteryResidueMileage', 'evResidueMileage']);
  const oil = rawMile(root, ['oilResidueMileage', 'fuelMileageRemaining', 'fuelResidueMileage',
    'gasolineResidueMileage', 'oilResidue', 'fuelRange']);
  const tot = rawMile(root, ['availableMileage', 'endurance', 'totalResidueMileage', 'residueMileage']);
  const rtRaw = pickKey(root, ['reportTime', 'lastReportTime', 'updateTime']);
  const rt = Number(rtRaw);
  const hm = (!isNaN(rt) && rt > 1600000000000) ? hhmmOf(rt) : hhmmOf(Date.now());
  const soc = (socRaw.length > 0 && !isNaN(socN) && socN >= 0 && socN <= 100) ? String(Math.round(socN)) : '';
  const fuel = (fuelRaw.length > 0 && !isNaN(fuelN) && fuelN >= 0 && fuelN < 254) ? String(Math.round(fuelN)) : '';
  if (soc.length === 0 && fuel.length === 0 && ev.length === 0 && oil.length === 0) {
    return null;
  }
  return {
    soc: soc,
    fuel: fuel,
    evRange: ev,
    oilRange: oil,
    range: tot.length > 0 ? tot : (ev.length > 0 && oil.length > 0 ? String(Number(ev) + Number(oil)) : ev),
    hm: hm
  };
}

/**
 * 从文件读快照 —— **跨进程唯一可靠的通道**。
 * preferences 在本进程里是启动那一刻的缓存副本：实测扩展读到的 rev 三分钟不变、
 * snapAt 是 NaN（旧版没这字段），清缓存 + 重读也不生效，所以 App 每次推送都另写一份
 * filesDir/card_snap.json，这里直接读文件。
 */
function snapFilePaths(ctx: Context): string[] {
  const out: string[] = [];
  try {
    out.push(ctx.filesDir + '/card_snap.json');
  } catch (e) {
    // 有些扩展上下文取不到 filesDir
  }
  // 兜底候选：扩展和 UIAbility 的 filesDir 理论上同一个（.../haps/entry/files），
  // 万一路径不一致也能读到（两条都是同一沙箱内）
  out.push('/data/storage/el2/base/haps/entry/files/card_snap.json');
  out.push('/data/storage/el2/base/files/card_snap.json');
  return out;
}

function snapFromFile(ctx: Context): CardSnap | null {
  const paths = snapFilePaths(ctx);
  for (let i = 0; i < paths.length; i++) {
    try {
      if (!fs.accessSync(paths[i])) {
        continue;
      }
      const txt = fs.readTextSync(paths[i]);
      if (txt.length === 0) {
        continue;
      }
      const o = JSON.parse(txt) as CardSnap;
      if (o === null || o.status === undefined) {
        continue;
      }
      return o;
    } catch (e) {
      continue;
    }
  }
  return null;
}

function tokenOf(p: preferences.Preferences | null): string {
  if (p === null) {
    return '';
  }
  try {
    return str(p, 'token', '');
  } catch (e) {
    return '';
  }
}

export default class NetaFormAbility extends FormExtensionAbility {
  /** 快照来源：'file' = 文件通道（跨进程可靠）/ 'pref' = 偏好（可能是旧缓存） */
  private snapSrc: string = '';
  /**
   * 取「能读到快照」的偏好实例。
   * 清缓存后立刻 getSync 有加载竞态（实测 token 读到空串、cardUpd 却读到了），
   * 所以这里清缓存后等一下再读，最多试 6 轮；都不行就退回旧键。
   */
  private async freshSnap(): Promise<CardSnap | null> {
    // ① 文件（App 每 2 秒写，永不缓存）
    const fromFile = snapFromFile(this.context as Context);
    if (fromFile !== null) {
      this.snapSrc = 'file';
      return fromFile;
    }
    this.snapSrc = 'pref';
    // ② 退回 preferences，并强制丢缓存重读
    let p = prefs(this.context);
    const aliveAt = p.getSync('lastAlive', 0) as number;
    const appAlive = aliveAt > 0 && (Date.now() - aliveAt) < 40 * 1000;
    let best = parseSnap(p);
    for (let i = 0; i < 8; i++) {
      try {
        preferences.removePreferencesFromCacheSync(this.context as Context, { name: PREF_NAME });
      } catch (e) {
        // 清缓存失败就继续用当前实例
      }
      await new Promise<void>((r) => setTimeout(r, 60));
      p = prefs(this.context);
      const s = parseSnap(p);
      if (s === null) {
        continue;
      }
      // App 活着时要求快照够新；App 不在时读到什么就用什么（那时磁盘上的就是最新）
      const age = Date.now() - s.snapAt;
      if (!appAlive || age < 3 * 60 * 1000) {
        return s;
      }
      best = s;
    }
    return best !== null ? best : legacySnap(p);
  }

  /** 快照写回：文件（跨进程唯一通道）+ 偏好/旧键各一份 */
  private saveSnap(s: CardSnap): void {
    const json = JSON.stringify(s);
    // 文件优先：App 也是读文件的，两边才不会各说各话
    try {
      const dir = (this.context as Context).filesDir;
      const tmp = dir + '/card_snap.json.tmp';
      const dst = dir + '/card_snap.json';
      const f = fs.openSync(tmp, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      fs.writeSync(f.fd, json);
      fs.closeSync(f);
      try {
        fs.unlinkSync(dst);
      } catch (e) {
        // 目标不存在
      }
      fs.renameSync(tmp, dst);
    } catch (e) {
      // 文件写不成还有偏好兜底
    }
    try {
      const p = prefs(this.context);
      p.putSync(SNAP_KEY, json);
      // 旧键一起写，兼容；App 侧 Store.refresh() 之后也能读到新锁态
      p.putSync('cardStatus', s.status);
      p.putSync('cardOk', s.ok);
      p.putSync('cardUpd', s.upd);
      p.putSync('cardLockOpen', s.lockOn);
      p.putSync('cardTrunkOpen', s.trunkOn);
      p.flush();
    } catch (e) {
      // 写失败不影响已下发的指令
    }
  }

  /** 推给**所有**卡片：只推被操作那一张，是"两张卡不同步"的另一半原因 */
  private async pushAll(s: CardSnap): Promise<number> {
    const ids: string[] = [];
    const dims: string[] = [];
    try {
      const rf = await formProvider.getPublishedRunningFormInfos();
      for (let i = 0; i < rf.length; i++) {
        ids.push(rf[i].formId);
        dims.push(dimName(rf[i].dimension));
      }
    } catch (e) {
      // 低版本系统没有该接口 → 用偏好里登记的清单
    }
    if (ids.length === 0) {
      try {
        const p = prefs(this.context);
        const arr = str(p, 'formIds', '').split(',');
        for (let i = 0; i < arr.length; i++) {
          const fid = arr[i].trim();
          if (fid.length >= 6) {
            ids.push(fid);
            dims.push(str(p, 'dim:' + fid, ''));
          }
        }
      } catch (e) {
        // 没有可推的卡片
      }
    }
    let sent = 0;
    for (let i = 0; i < ids.length; i++) {
      try {
        await formProvider.updateForm(ids[i], formBindingData.createFormBindingData(snapToData(s, dims[i])));
        sent++;
      } catch (e) {
        // 卡片可能已被移除
      }
    }
    return sent;
  }

  /**
   * 系统定时刷新（updateDuration=1 → 30 分钟一次）：按快照把这张卡重画一遍。
   * 以前这里只打日志，漏登记的卡片就一直空着。
   */
  onUpdateForm(formId: string): void {
    this.refresh(formId).catch(() => {
      // 卡片可能已被移除
    });
  }

  private async refresh(formId: string): Promise<void> {
    const s = await this.freshSnap();
    this.trace('src=' + this.snapSrc + ' rev=' + (s === null ? '-' : String(s.rev))
      + ' age=' + (s === null ? '-' : (String(Math.round((Date.now() - s.snapAt) / 1000)) + 's'))
      + ' logged=' + (s === null ? '-' : s.logged)
      + ' tk=' + (s === null ? '-' : String(s.tk.length)));
    let dim = '';
    try {
      const info = await formProvider.getPublishedRunningFormInfoById(formId);
      dim = dimName(info.dimension);
    } catch (e) {
      dim = '';
    }
    try {
      const p = prefs(this.context);
      if (dim.length === 0) {
        dim = str(p, 'dim:' + formId, '');
      }
      // ★ 安全网：如果连文件通道也读不到（还停在偏好旧缓存），就别推 —— 否则会拿旧数据
    // 覆盖 App 刚推上去的正确状态（用户看到的就是"又变回点卡片登录"）。
    // App 活着时它的推送才是权威；App 不在时偏好里就是磁盘最新值，可以推。
    let appAlive = false;
    try {
      const ap = prefs(this.context).getSync('lastAlive', 0) as number;
      appAlive = ap > 0 && (Date.now() - ap) < 40 * 1000;
    } catch (e) {
      appAlive = false;
    }
    if (this.snapSrc !== 'file' && appAlive) {
      this.trace('跳过推送（读不到文件快照，App 在跑，别用旧缓存覆盖）');
      return;
    }
    // formId / 尺寸补登记，App 侧推送清单用得上
      const cur = str(p, 'formIds', '');
      if (cur.indexOf(formId) < 0) {
        p.putSync('formIds', cur.length === 0 ? formId : (cur + ',' + formId));
      }
      if (dim.length > 0) {
        p.putSync('dim:' + formId, dim);
      }
      p.flush();
    } catch (e) {
      // 登记失败不影响显示
    }
    const data = snapToData(s, dim);
    // 【b6083】快照过期 → 向云端要一次车况（车机睡了云端也给得出最后一次上报，带时刻）。
    //   换算与字段名沿用 App 侧同一套（getAppVehicleV2Data + initElectricAndGas 口径）。
    const stale = s === null || s.snapAt === 0 || (Date.now() - s.snapAt) > 2 * 60 * 1000;
    if (stale) {
      const cv = await fetchCloudCard(prefs(this.context));
      if (cv !== null) {
        if (cv.soc.length > 0) {
          data.soc = cv.soc;
        }
        if (cv.fuel.length > 0) {
          data.fuel = cv.fuel;
        }
        if (cv.evRange.length > 0) {
          data.evRange = cv.evRange;
        }
        if (cv.oilRange.length > 0) {
          data.oilRange = cv.oilRange;
        }
        if (cv.range.length > 0) {
          data.range = cv.range;
        }
        data.status = '云端 · 数据 ' + cv.hm;
        data.ok = '2';
        this.trace('云端兜底: soc=' + cv.soc + '% fuel=' + cv.fuel + '% 电' + cv.evRange
          + ' 油' + cv.oilRange + ' @' + cv.hm);
      } else {
        this.trace('云端兜底不可用，保持本地快照');
      }
    }
    await formProvider.updateForm(formId, formBindingData.createFormBindingData(data));
  }

  onAddForm(want: Want): formBindingData.FormBindingData {
    let dim = '';
    try {
      const params = want.parameters;
      if (params !== undefined) {
        const dv = params[formInfo.FormParam.DIMENSION_KEY];
        if (dv !== undefined) {
          dim = dimName(Number(dv));
        }
      }
    } catch (e) {
      dim = '';
    }
    let p: preferences.Preferences | null = null;
    try {
      p = prefs(this.context);
      const id = formIdOf(want);
      if (id.length > 0) {
        const cur = str(p, 'formIds', '');
        if (cur.indexOf(id) < 0) {
          p.putSync('formIds', cur.length === 0 ? id : (cur + ',' + id));
        }
        if (dim.length > 0) {
          p.putSync('dim:' + id, dim);
        }
        p.flush();
      }
    } catch (e) {
      p = null;
    }
    let s = p === null ? null : parseSnap(p);
    if (s === null) {
      s = legacySnap(p);
    }
    return formBindingData.createFormBindingData(snapToData(s, dim));
  }

  onRemoveForm(formId: string): void {
    try {
      const p = prefs(this.context);
      const arr = str(p, 'formIds', '').split(',');
      const keep: string[] = [];
      for (let i = 0; i < arr.length; i++) {
        const x = arr[i].trim();
        if (x.length > 0 && x !== formId) {
          keep.push(x);
        }
      }
      p.putSync('formIds', keep.join(','));
      p.flush();
    } catch (e) {
      // 忽略
    }
  }

  /** 卡片按钮点击 → 后台直接下发云端指令，然后把结果刷回**所有**卡片 */
  async onFormEvent(formId: string, message: string): Promise<void> {
    // 事件回执：卡片按钮有没有真的把消息送到扩展。App 的 [form] 日志会打印 'extEvt'，
    // 万一"点了没反应"，看这条就能区分「点击没到扩展」和「到了但下发失败」。
    this.trace('到 onFormEvent op=' + message);
    let op = '';
    try {
      const m = JSON.parse(message) as CardMsg;
      op = m.op === undefined ? '' : m.op;
    } catch (e) {
      op = '';
    }
    if (op !== 'lock' && op !== 'trunk' && op !== 'find') {
      this.trace('未知 op: ' + message);
      return;
    }
    try {
      await this.doEvent(formId, op);
    } catch (e) {
      this.trace('异常: ' + (e as Error).message);
      const s = await this.freshSnap();
      if (s !== null) {
        s.status = '指令异常：' + (e as Error).message;
        s.ok = '0';
        await this.pushAll(this.stamp(s));
      }
    }
  }

  /** 把事件/结果写进偏好，App 日志里能看到（卡片扩展没有日志上传通道） */
  private trace(msg: string): void {
    try {
      const p = prefs(this.context);
      p.putSync('extEvt', nowHm() + ' ' + msg);
      p.flush();
    } catch (e) {
      // 记不上就算了
    }
  }

  /** 卡片按钮的真正处理（被 onFormEvent 包在 try/catch 里） */
  private async doEvent(formId: string, op: string): Promise<void> {

    let s = await this.freshSnap();
    if (s === null) {
      s = legacySnap(prefs(this.context));
    }
    if (s === null) {
      return;
    }
    let p: preferences.Preferences | null = null;
    try {
      p = prefs(this.context);
    } catch (e) {
      p = null;
    }
    // ★ 用户定调（2026-10-28 19:3x）：卡片按钮不能只有云端一条路——云端不通要走蓝牙。
    //   蓝牙会话在 App 进程（本扩展没有蓝牙会话），所以：
    //   ① App 还活着（30 秒内有心跳）→ 把指令写进 pref 交给 App，它内部就是
    //      「云端 → 失败/无 token/被拒 → 蓝牙近场」的完整兜底；
    //   ② App 不在 → 本扩展只能走云端，失败就如实告诉用户"打开 App 可走蓝牙"。
    const aliveAt = p === null ? 0 : (p.getSync('lastAlive', 0) as number);
    const appAlive = aliveAt > 0 && (Date.now() - aliveAt) < 40 * 1000;
    if (appAlive) {
      this.trace('转 App 执行 op=' + op + '（心跳 ' + Math.round((Date.now() - aliveAt) / 1000) + 's 前）');
      const cmd: CardCmd = { op: op, at: Date.now() };
      // 写文件（不用 pref：App 进程的 preferences 也停在启动那一刻，看不见这里的写入）
      try {
        const dir = (this.context as Context).filesDir;
        const tmp = dir + '/card_cmd.json.tmp';
        const dst = dir + '/card_cmd.json';
        const f = fs.openSync(tmp, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
        fs.writeSync(f.fd, JSON.stringify(cmd));
        fs.closeSync(f);
        try {
          fs.unlinkSync(dst);
        } catch (e) {
          // 目标不存在
        }
        fs.renameSync(tmp, dst);
      } catch (e) {
        this.trace('写 card_cmd 失败: ' + (e as Error).message);
        // 文件写不成再退回 pref
        try {
          const pp = prefs(this.context);
          pp.putSync('cardCmd', JSON.stringify(cmd));
          pp.flush();
        } catch (e2) {
          // 都不成只能放弃
        }
      }
      s.status = '已转 App · 云端不通走蓝牙';
      s.ok = '2';
      s = this.stamp(s);
      await this.pushAll(s);
      return;
    }

    const token = s.tk.length > 0 ? s.tk : tokenOf(p);
    // App 不在时只能走云端；连 token 都没有就如实提示（打开 App 就能走蓝牙）
    if (token.length === 0) {
      this.trace('App 不在且无 token tk=0 keyOk=' + s.keyOk);
      s.status = s.keyOk === '1' ? '打开 App 后可蓝牙控车' : '先在 App 里登录再点';
      s.ok = '0';
      s = this.stamp(s);
      await this.pushAll(s);
      return;
    }
    const vin = p === null ? '' : str(p, 'vin', '');
    const serial = p === null ? '' : str(p, 'serialNo', '');

    const curLock = s.lockOn === '1';
    const curTrunk = s.trunkOn === '1';
    let opr = 0;
    let nextState = false;
    let doing = '';
    if (op === 'lock') {
      nextState = !curLock;
      opr = nextState ? 1 : 2;          // 1 解锁 / 2 上锁（实测可用）
      doing = nextState ? '车门锁：解锁' : '车门锁：上锁';
    } else if (op === 'find') {
      // 寻车：官方表 CAR_SEARCH = opr 8
      nextState = false;
      opr = 8;
      doing = '寻车（鸣笛闪灯）';
    } else {
      nextState = !curTrunk;
      // 【2026-10-25 21:0x】原来写 3/4 —— 实测这两个 opr 在这台车上动的是**天窗**，
      // 所以卡片上的尾门按钮以前点了不是没反应、就是误开天窗。真值：10 开 / 11 关。
      opr = nextState ? 10 : 11;
      doing = nextState ? '后备箱：打开' : '后备箱：关闭';
    }

    let status = '';
    let ok = s.ok;
    try {
      const r = await Provision.rvcAllFast(token, vin, opr, serial);
      if (r.ok) {
        if (op === 'lock') {
          s.lockOn = nextState ? '1' : '0';
        } else if (op === 'trunk') {
          s.trunkOn = nextState ? '1' : '0';
        }
        status = doing + '已下发';
        ok = '1';
      } else if (r.code === 110516) {
        status = '账号已在别处登录，去 App 重新登录';
      } else {
        // 云端不成时明确指向蓝牙：App 在后台跑着点一下就能走蓝牙近场
        status = doing + '云端失败: ' + r.message + '（打开 App 可走蓝牙）';
      }
    } catch (e) {
      status = '云端不通，打开 App 可走蓝牙';
    }
    this.trace('结果 ' + status + ' (tk=' + token.length + ' vin=' + vin.length + ')');
    s.status = status;
    s.ok = ok;
    s = this.stamp(s);
    // 快照 + 旧键一次写完，再把新状态推给所有卡片 → 两张卡不会再一真一假
    this.saveSnap(s);
    await this.pushAll(s);
  }

  /** 盖时间戳 + rev 递增 */
  private stamp(s: CardSnap): CardSnap {
    s.upd = nowHm();
    s.rev = s.rev + 1;
    return s;
  }
}
