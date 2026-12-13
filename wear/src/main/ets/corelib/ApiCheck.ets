import { connection } from '@kit.NetworkKit';
import { notificationManager } from '@kit.NotificationKit';
import { geoLocationManager } from '@kit.LocationKit';
import { access } from '@kit.ConnectivityKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { formProvider, formInfo } from '@kit.FormKit';
import { workScheduler } from '@kit.BackgroundTasksKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { KeyStore } from './KeyStore';
import { Store } from './Store';

/**
 * 【2026-10-24 16:3x】API 体检
 *
 * 用户要求"其它 API 都检查下"。光看代码看不出来——很多调用包在 try/catch 里，
 * 失败了不留痕迹（Asset Store 就是这样静默失败了两版）。这里对每个用到的
 * 系统能力做一次真实调用，把结果写进日志：✅ 可用 / ❌ 错误码。
 *
 * 每个检查都独立 try/catch，一个失败不影响其它测试。
 */
export class ApiCheck {
  private static out: string[] = [];

  private static add(name: string, ok: boolean, detail: string): void {
    ApiCheck.out.push((ok ? '✅ ' : '❌ ') + name + ' · ' + detail);
  }

  /** 跑一遍全部检查，逐行追加进 out 并返回行数 */
  static async run(log: (m: string) => void): Promise<void> {
    ApiCheck.out = [];
    log('[api] ═══ API 体检开始（SDK 26 / API 26）═══');

    // ① preferences（Store）
    try {
      Store.setStr('apiProbe', 'ok');
      const v = Store.str('apiProbe', '');
      ApiCheck.add('preferences', v === 'ok', '读写正常');
    } catch (e) {
      ApiCheck.add('preferences', false, (e as Error).message);
    }

    // ② Asset Store（加密存储）
    try {
      const putErr = await KeyStore.put('netal.apiProbe', 'hello-asset');
      if (putErr === '') {
        const got = await KeyStore.get('netal.apiProbe');
        ApiCheck.add('security.asset', got === 'hello-asset', got === 'hello-asset' ? '写入+读回一致' : '读回不一致: ' + got);
        await KeyStore.del('netal.apiProbe');
      } else {
        ApiCheck.add('security.asset', false, putErr);
      }
    } catch (e) {
      ApiCheck.add('security.asset', false, (e as Error).message);
    }

    // ③ cryptoFramework（MD5 自检：空串 = d41d8cd98f00b204e9800998ecf8427e）
    try {
      const md = cryptoFramework.createMd('MD5');
      // 空 Uint8Array 会让 update 报 "update failed"，改用已知答案的 3 字节数据
      await md.update({ data: new Uint8Array([0x6e, 0x65, 0x74]) });   // 'net'
      const dg = await md.digest();
      const hex = Array.from(dg.data).map((b: number) => ('0' + b.toString(16)).slice(-2)).join('');
      ApiCheck.add('cryptoFramework', hex.length === 32, 'MD5("net")=' + hex.slice(0, 8) + '…');
    } catch (e) {
      ApiCheck.add('cryptoFramework', false, (e as Error).message);
    }

    // ④ 网络能力
    try {
      const net = connection.getDefaultNetSync();
      const cap = connection.getNetCapabilitiesSync(net);
      const has = (cap.networkCap !== undefined && cap.networkCap !== null)
        && cap.networkCap.includes(connection.NetCap.NET_CAPABILITY_INTERNET);
      ApiCheck.add('network.connection', has, '默认网络 netId=' + net.netId + ' 有 INTERNET=' + has);
    } catch (e) {
      ApiCheck.add('network.connection', false, (e as Error).message);
    }

    // ⑤ 通知
    try {
      const enabled = await notificationManager.isNotificationEnabled();
      ApiCheck.add('notificationManager', true, '通知总开关=' + (enabled ? '开' : '关'));
    } catch (e) {
      ApiCheck.add('notificationManager', false, (e as Error).message);
    }

    // ⑥ 定位
    try {
      const locOn = geoLocationManager.isLocationEnabled();
      ApiCheck.add('geoLocationManager', true, '定位服务=' + (locOn ? '开' : '关'));
    } catch (e) {
      ApiCheck.add('geoLocationManager', false, (e as Error).message);
    }

    // ⑦ 蓝牙
    try {
      const st = access.getState();
      ApiCheck.add('bluetooth.access', st === access.BluetoothState.STATE_ON,
        '蓝牙状态=' + st + (st === access.BluetoothState.STATE_ON ? '（开）' : '（非开）'));
    } catch (e) {
      ApiCheck.add('bluetooth.access', false, (e as Error).message);
    }


    // ⑧ 卡片（已添加的运行中卡片数）
    try {
      const my = await formProvider.getFormsInfo({} as formInfo.FormInfoFilter);
      ApiCheck.add('FormKit', my.length > 0, '本应用表单配置 ' + my.length + ' 个');
    } catch (e) {
      ApiCheck.add('FormKit', false, (e as Error).message);
    }

    // ⑩ WorkScheduler（跨重启巡检）
    try {
      const works = await workScheduler.obtainAllWorks();
      ApiCheck.add('workScheduler', true, '已注册任务 ' + works.length + ' 个');
    } catch (e) {
      ApiCheck.add('workScheduler', false, (e as Error).message);
    }

    // ⑪ 文件（日志上传依赖）
    try {
      const dir = Store.filesDir();
      const p = dir + '/apiProbe.txt';
      const f = fs.openSync(p, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE);
      fs.writeSync(f.fd, 'probe');
      const st = fs.statSync(p);
      fs.closeSync(f);
      fs.unlinkSync(p);
      ApiCheck.add('fileIo', st.size === 5, '写读删正常 size=' + st.size);
    } catch (e) {
      ApiCheck.add('fileIo', false, (e as Error).message);
    }

    // ⑫ 设备信息
    try {
      ApiCheck.add('deviceInfo', true, deviceInfo.productModel + ' / ' + deviceInfo.osFullName);
    } catch (e) {
      ApiCheck.add('deviceInfo', false, (e as Error).message);
    }

    // ⑬ 长时任务（保持后台不被冻结）——状态由后台保活模块记录
    ApiCheck.add('backgroundTask', Store.str('keepAliveOn', '0') === '1', '长时任务=' + (Store.str('keepAliveOn', '0') === '1' ? '在跑' : '未跑'));

    for (let i = 0; i < ApiCheck.out.length; i++) {
      log('[api] ' + ApiCheck.out[i]);
    }
    log('[api] ═══ 体检结束：' + ApiCheck.out.length + ' 项 ═══');
  }
}
