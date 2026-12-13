import { http } from '@kit.NetworkKit';
import { NavBar } from './components/NavBar';
import { Theme } from '../core/Theme';
import { Store } from '../core/Store';
import { Provision } from '../core/Provision';
import { LogFile } from '../core/LogFile';

/**
 * 360 环视寻车（A 方案：云端唤醒拍照 + 车机本地取图）
 *
 * 【2026-11-14 实车抓包结论（07-文档/360寻车-车机侧链路-20261114.md）】
 *   ① 车下电休眠时，云端 car_find 指令能让 TBOX 发中断唤醒整机
 *      （kernel: pm_system_irq_wakeup 204 → POWER_DOWN → REMOTE_POWER_ON），
 *      从点击到照片落盘约 25 秒；唤醒后车机可在线约 10~15 分钟。
 *   ② 车机收到 TBOX 广播后自己拍照，两张图都落在车机本地：
 *        /storage/emulated/0/DCIM/avm/HzFindCar/carsearch.jpg          四宫格 前/后/左/右
 *        /storage/emulated/0/DCIM/find_car_dvr/YYYYmmdd_HHMMSS_Local.jpg 前视单张
 *   ③ 阿里云 OSS 那两个预签名 URL 只能 PUT（GET 403），所以不走 OSS，
 *      由 NAS 从车机把图拉走再给 App（/neta/findcar/latest）。
 *
 * 触发用的云端接口与官方一致：
 *   HzCameraCmdBody(TAKE_PHOTO=20, PANORAMIC=1, angleOfView=2)
 *   → NetCtrlCmdConverter → NetCmdEntity(opr=20, params=[{device:1, angleOfView:2}])
 *   → POST pivot/rvc-api/remoteControl/1.0/rvcAll
 */

const NETA_BASE: string = 'https://neta.example.com:10845/neta';
const PHOTO_PARAMS: string = '[{"device":1,"angleOfView":2}]';
/** 轮询节奏：3 秒一次、共 24 次 ≈ 72 秒（唤醒车约 25 秒，留足余量） */
const POLL_TIMES: number = 34;
const POLL_GAP: number = 3000;

interface FindFile {
  name: string;
  url: string;
  bytes: number;
  /** 车机原图修改时间（ms）。拼接图 carsearch.jpg 是每次覆盖，车机没重拼时会把旧图递过来 */
  taken?: number;
}

interface FindResp {
  ok: boolean;
  car_online: boolean;
  dir: string;
  error: string;
  files: FindFile[];
}

function sleep(ms: number): Promise<void> {
  return new Promise<void>((res) => {
    setTimeout(() => {
      res();
    }, ms);
  });
}

function clockOf(ms: number): string {
  const d = new Date(ms);
  const p = (n: number): string => (n < 10 ? '0' + n : '' + n);
  return p(d.getHours()) + ':' + p(d.getMinutes()) + ':' + p(d.getSeconds());
}

/** avm_carsearch.jpg → 四宫格；xxx_Local.jpg → 前视单张 */
function _two(n: number): string {
  return n < 10 ? '0' + n : '' + n;
}

/** 拼接图不是本次的，就把车机那张原图的时间写出来，别让它冒充「刚拍的」 */
function labelOfFile(f: FindFile): string {
  const base = labelOf(f.name);
  if ((f.taken ?? 0) > 0 && Date.now() - (f.taken ?? 0) > 10 * 60 * 1000) {
    const d = new Date(f.taken ?? 0);
    return base + '（车机原图 ' + _two(d.getMonth() + 1) + '-' + _two(d.getDate()) + ' '
      + _two(d.getHours()) + ':' + _two(d.getMinutes()) + '，不是本次）';
  }
  return base;
}

function labelOf(name: string): string {
  if (name.indexOf('avm') >= 0) {
    return '四周四宫格（车前 / 车后 / 左侧 / 右侧）';
  }
  if (name.indexOf('Local') >= 0) {
    return '车前单张（行车记录仪）';
  }
  return name;
}

/**
 * 让 NAS 后台去车机拉图（秒回）。
 * 公网反代只有 12 秒读超时，而车机没醒时一次拉取要 20 秒以上，
 * 所以拉取和查询必须拆开：pull 点火，latest 查结果。
 */
async function nasPull(): Promise<boolean> {
  const req = http.createHttp();
  try {
    const resp = await req.request(NETA_BASE + '/findcar/pull', {
      method: http.RequestMethod.GET,
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: 5000,
      readTimeout: 8000
    });
    const obj = JSON.parse(resp.result as string) as Record<string, Object>;
    return obj['running'] === true || obj['started'] === true;
  } catch (e) {
    return false;
  } finally {
    req.destroy();
  }
}

/** 拉 NAS：/neta/findcar/latest?since=<ms> */
async function nasFindCar(sinceMs: number): Promise<FindResp> {
  const out: FindResp = { ok: false, car_online: false, dir: '', error: '', files: [] };
  const req = http.createHttp();
  const url = NETA_BASE + '/findcar/latest?since=' + sinceMs;
  try {
    const resp = await req.request(url, {
      method: http.RequestMethod.GET,
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: 8000,
      readTimeout: 20000
    });
    const body = resp.result as string;
    const obj = JSON.parse(body) as Record<string, Object>;
    out.ok = obj['ok'] === true;
    out.car_online = obj['car_online'] === true;
    out.dir = obj['dir'] !== undefined && obj['dir'] !== null ? String(obj['dir']) : '';
    if (obj['error'] !== undefined && obj['error'] !== null) {
      out.error = String(obj['error']);
    }
    const fs = obj['files'] as Record<string, Object>;
    if (fs !== undefined && fs !== null) {
      const keys = Object.keys(fs);
      for (let i = 0; i < keys.length; i++) {
        const k = keys[i];
        const one = fs[k] as Record<string, Object>;
        const rel = one !== undefined && one['url'] !== undefined ? String(one['url']) : '';
        if (rel.length > 0) {
          let bytes = 0;
          if (one['bytes'] !== undefined && one['bytes'] !== null) {
            bytes = Number(one['bytes']);
          }
          out.files.push({ name: k, url: NETA_BASE + rel, bytes: bytes });
        }
      }
    }
  } catch (e) {
    out.error = 'NAS 取图失败: ' + (e as Error).message;
  } finally {
    req.destroy();
  }
  return out;
}

@Entry
@Component
struct FindCarPage {
  @StorageProp('statusBarH') statusBarH: number = 0;
  @State busy: boolean = false;
  @State msg: string = '';
  @State err: string = '';
  @State files: FindFile[] = [];
  /** 云端四视图（车机上传到云、按 eventId 换到的图片地址） */
  @State cloudImgs: string[] = [];
  @State shotAt: number = 0;
  @State dir: string = '';
  /** 图都加载完就让 NAS 删掉那批图（车机原图拉完就删了，NAS 也要清） */
  @State loadedCount: number = 0;
  @State acked: boolean = false;

  private serial(): string {
    let s = Store.str('serialNo', '');
    if (s.length === 0) {
      s = Math.random().toString(36).substring(2, 18);
      Store.setStr('serialNo', s);
    }
    return s;
  }

  /**
   * 一次完整的「拍照 → 取图」。
   * 【关键时序】云端受理后车机要 25 秒才拍完，而车机被唤醒后只在线约 10 分钟，
   * 所以受理后必须马上开始轮询，不能等用户再点。
   */
  async snap(): Promise<void> {
    // 外层兜底：任何异常都要留痕，否则界面上只会看到按钮一直转
    LogFile.append('[findcar] 点了拍照 busy=' + this.busy);
    try {
      await this.snapInner();
    } catch (e) {
      const m = (e as Error).message;
      LogFile.append('[findcar] 异常: ' + m);
      this.err = '拍照流程异常: ' + m;
      this.msg = '';
      this.busy = false;
    }
  }

  private async snapInner(): Promise<void> {
    if (this.busy) {
      return;
    }
    const token = Store.str('token', '');
    const vin = Store.str('vin', '');
    LogFile.append('[findcar] token 长度=' + token.length + ' vin=' + vin);
    if (token.length === 0 || vin.length === 0) {
      LogFile.append('[findcar] 没登录态，退出');
      this.err = '请先登录再使用';
      return;
    }
    this.busy = true;
    this.err = '';
    this.files = [];
    this.cloudImgs = [];
    this.loadedCount = 0;
    this.acked = false;
    this.dir = '';
    this.shotAt = 0;
    const t0 = Date.now();
    // 【2026-12-11】官方相机协议里 device 是选择哪路相机（1 全景 / 2 行车记录仪 / 3 主监控），
    //   我们以前固定 device=1，所以永远只有前视。三路各发一次，看车机分别落什么文件。
    const devs: number[] = [1, 2, 3];
    let evId: string = '';
    for (let di = 0; di < devs.length; di++) {
      const params = '[{"device":' + devs[di] + ',"angleOfView":2}]';
      this.msg = '正在下发拍照指令（相机 ' + devs[di] + '，会唤醒车辆）…';
      const rr = await Provision.rvcAll(token, vin, 20, this.serial(), '', params);
      LogFile.append('[findcar] 相机 ' + devs[di] + ' 云控 code=' + rr.code + ' eventId=' + rr.data);
      if (di === 0) {
        if (!rr.ok) {
          LogFile.append('[findcar] 云控拍照失败 code=' + rr.code + ' msg=' + rr.message);
          this.err = '云端拒绝：' + rr.message + '（code=' + rr.code + '）';
          this.msg = '';
          this.busy = false;
          return;
        }
        // rvcAll 成功时 data 就是 eventId（官方同款），用它换云端图
        evId = rr.data;
      }
      await sleep(1500);
    }
    LogFile.append('[findcar] 三路相机已下发，eventId=' + evId);
    this.msg = '云端已受理，车机正在醒来并拍照…';
    await nasPull();
    for (let i = 0; i < POLL_TIMES; i++) {
      await sleep(POLL_GAP);
      // 每 4 次（约 12 秒）补一次点火：后台拉取失败/超时后要能再试
      if (i > 0 && i % 4 === 0) {
        await nasPull();
      }
      if (evId.length > 0 && this.cloudImgs.length === 0) {
        await this.pullCloudImgs(token, vin, evId);
      }
      const f = await nasFindCar(t0);
      if (f.ok && f.files.length > 0) {
        this.files = f.files;
        this.dir = f.dir;
        this.shotAt = Date.now();
        // 【b6125】四宫格要车机把环视界面顶起来才拼，通常比前视晚 20~60 秒才落盘：
        //   前视先显示，继续盯着，四宫格一到就补上，别让用户以为只有前面。
        let hasAvm: boolean = false;
        for (let k = 0; k < f.files.length; k++) {
          if (f.files[k].name.indexOf('avm') >= 0) {
            hasAvm = true;
          }
        }
        const secGot = Math.round((Date.now() - t0) / 1000);
        if (hasAvm || this.cloudImgs.length > 0 || secGot > 78) {
          this.msg = '';
          this.busy = false;
          return;
        }
        this.msg = '前视已到，四宫格还在车机上拼（已等 ' + secGot + ' 秒）…';
        continue;
      }
      const sec = Math.round((Date.now() - t0) / 1000);
      if (f.error.length > 0 && f.error.indexOf('还没拿到') < 0) {
        this.msg = f.error + '（已等 ' + sec + ' 秒，继续试）';
      } else {
        this.msg = '等待车辆唤醒并拍照…（车下电时约需 25 秒，已等 ' + sec + ' 秒）';
      }
    }
    this.err = '等了 72 秒还没拿到图。可能原因：车机没被唤醒（4G 信号弱）、'
      + '相机在充电/低电时不给拍，或者 NAS 到车机的隧道断了。';
    this.msg = '';
    this.busy = false;
  }

  /** 全部图加载完成 → 通知 NAS 删掉这一批（车机侧在拉取时已删） */
  async ackDelete(): Promise<void> {
    if (this.acked || this.dir.length === 0) {
      return;
    }
    this.acked = true;
    const req = http.createHttp();
    try {
      await req.request(NETA_BASE + '/findcar/ack?dir=' + this.dir, {
        method: http.RequestMethod.GET,
        connectTimeout: 4000,
        readTimeout: 6000
      });
      LogFile.append('[findcar] 已通知 NAS 清理 ' + this.dir);
    } catch (e) {
      LogFile.append('[findcar] 清理请求失败: ' + (e as Error).message);
    } finally {
      req.destroy();
    }
  }

  onImgLoaded(): void {
    this.loadedCount++;
    if (this.files.length > 0 && this.loadedCount >= this.files.length) {
      this.ackDelete();
    }
  }

  /** 用 eventId 换云端图片地址：车机拍完逐张上传，稍有延迟，所以每轮都试一次 */
  async pullCloudImgs(token: string, vin: string, evId: string): Promise<void> {
    const fr = await Provision.findFileUrl(token, vin, evId, this.serial());
    if (!fr.ok) {
      LogFile.append('[findcar] findFileUrl 失败 code=' + fr.code + ' msg=' + fr.message
        + ' data=' + fr.data.substring(0, 200));
      return;
    }
    LogFile.append('[findcar] findFileUrl ok eventId=' + evId + ' data=' + fr.data.substring(0, 400));
    try {
      const o = JSON.parse(fr.data) as Record<string, Object>;
      const fl = o['fileList'];
      if (fl === undefined || fl === null) {
        return;
      }
      const arr = fl as Object[];
      const urls: string[] = [];
      for (let j = 0; j < arr.length; j++) {
        const one = arr[j] as Record<string, Object>;
        const u = one['url'];
        if (u !== undefined && u !== null && String(u).length > 10) {
          urls.push(String(u));
        }
      }
      LogFile.append('[findcar] fileList ' + arr.length + ' 项，可用 ' + urls.length + ' 张'
        + (urls.length > 0 ? ' 首张=' + urls[0].substring(0, 90) : ''));
      if (urls.length > 0) {
        this.cloudImgs = urls;
      }
    } catch (e) {
      return;
    }
  }

  @Builder
  header() {
    NavBar({
      title: '360 环视',
      subtitle: '看一眼车周围 · 前后左右四个方向'
    })
    .padding({ left: 14, right: 14, top: 12, bottom: 12 })
    .backgroundColor(Theme.card)
  }

  @Builder
  actionCard() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text('拍照')
          .fontSize(Theme.fsSub)
          .fontColor(Theme.textOnBrand)
          .fontWeight(FontWeight.Medium)
        if (this.busy) {
          LoadingProgress().width(16).height(16).color(Theme.textOnBrand)
        }
      }
      .justifyContent(FlexAlign.Center)
      .width('100%')
      .height(40)
      .backgroundColor(this.busy ? Theme.brandDark : Theme.brand)
      .borderRadius(Theme.rPill)
      .hoverEffect(HoverEffect.Auto).onClick(() => {
        this.snap();
      })

      if (this.msg.length > 0) {
        Text(this.msg)
          .fontSize(11)
          .fontColor(Theme.text2)
          .width('100%')
          .textAlign(TextAlign.Center)
      }

      Text('点一下会唤醒车辆，约 25 秒出图。上面那张来自行车记录仪，'
        + '下面四宫格是环视拼接（车前 / 车后 / 左侧 / 右侧），车机下电也能拍。')
        .fontSize(Theme.fsTag)
        .fontColor(Theme.text3)
        .width('100%')
    }
    .width('100%')
    .padding(14)
    .backgroundColor(Theme.card)
    .borderRadius(Theme.rCard)
  }

  build() {
    Column() {
      this.header()

      Scroll() {
        Column({ space: Theme.gapCard }) {
          if (this.err.length > 0) {
            Row() {
              Text(this.err)
                .fontSize(Theme.fsSub)
                .fontColor(Theme.dangerText)
                .layoutWeight(1)
            }
            .width('100%')
            .padding(Theme.sp3)
            .backgroundColor(Theme.card)
            .borderRadius(Theme.rCard)
          }

          this.actionCard()

          if (this.cloudImgs.length > 0) {
            Column({ space: 8 }) {
              Text('云端四视图 · ' + this.cloudImgs.length + ' 张（车机直接上传，不依赖车机屏幕）')
                .fontSize(11)
                .fontColor(Theme.text2)
                .width('100%')
              ForEach(this.cloudImgs, (u: string, i: number) => {
                Image(u)
                  .width('100%')
                  .height(220)
                  .objectFit(ImageFit.Contain)
                  .borderRadius(Theme.rChip)
                  .backgroundColor(Theme.fill)
                Text('图 ' + (i + 1))
                  .fontSize(9)
                  .fontColor(Theme.text3)
                  .width('100%')
              }, (u: string) => u)
            }
            .width('100%')
            .padding(Theme.sp3)
            .backgroundColor(Theme.card)
            .borderRadius(Theme.rCard)
          }

          if (this.files.length > 0) {
            Column({ space: 4 }) {
              Text('已拍到（' + clockOf(this.shotAt) + '）')
                .fontSize(Theme.fsSub)
                .fontWeight(FontWeight.Medium)
                .fontColor(Theme.text1)
                .width('100%')
              Text('车机目录 ' + this.dir)
                .fontSize(Theme.fsTag)
                .fontColor(Theme.text3)
                .width('100%')
            }
            .width('100%')
            .padding(14)
            .backgroundColor(Theme.card)
            .borderRadius(Theme.rCard)

            ForEach(this.files, (f: FindFile) => {
              Column({ space: 8 }) {
                Text(labelOfFile(f))
                  .fontSize(11)
                  .fontColor(Theme.text2)
                  .width('100%')
                Image(f.url)
                  .width('100%')
                  .height(220)
                  .objectFit(ImageFit.Contain)
                  .borderRadius(Theme.rChip)
                  .backgroundColor(Theme.fill)
                  .onComplete(() => {
                    this.onImgLoaded();
                  })
                Text(Math.round(f.bytes / 1024) + ' KB · ' + f.name)
                  .fontSize(9)
                  .fontColor(Theme.text3)
                  .width('100%')
              }
              .width('100%')
              .padding(Theme.sp3)
              .backgroundColor(Theme.card)
              .borderRadius(Theme.rCard)
            }, (f: FindFile) => f.name)
          }
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 12, bottom: 24 })
      }
      .layoutWeight(1)
      .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
    .padding({ top: this.statusBarH })
    .backgroundColor(Theme.bg)
  }
}
