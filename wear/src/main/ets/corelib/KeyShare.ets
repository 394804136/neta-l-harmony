import { ble } from '@kit.ConnectivityKit';
import { util } from '@kit.ArkTS';
import { Store } from './Store';

/**
 * 手机端「把手表钥匙递给手表」。
 *
 * 走 BLE 点对点：手机开一个只读的 GATT 服务，手表连上来把数据读走。
 * 不经过任何服务器，传完 120 秒自动关门；同一时刻只能被一台设备读到（读走即清空）。
 *
 * 数据 = 钥匙包 + 设备身份密钥（手表要用同一把身份，车端白名单才认）。
 */

export const KS_SERVICE: string = '0000A100-0000-1000-8000-00805F9B34FB';
const KS_META: string = '0000A101-0000-1000-8000-00805F9B34FB';
const KS_CHUNK: number = 400;
const KS_CHUNKS: number = 8;

export function ksChunkUuid(i: number): string {
  const hex = (16 + i).toString(16).toUpperCase();
  return '0000A1' + (hex.length < 2 ? ('0' + hex) : hex) + '-0000-1000-8000-00805F9B34FB';
}

export class KeyShare {
  private server: ble.GattServer | null = null;
  private chunks: Uint8Array[] = [];
  private timer: number = -1;
  private stopped: boolean = false;
  onLog: (m: string) => void = (m: string) => {};

  /** 组装要递出去的数据；缺任何一项都直接报错，不递半套 */
  buildPayload(): string {
    const keyData = Store.str('keyData', '');
    const pri = Store.str('devicePriDer', '');
    const pub = Store.str('devicePubDer', '');
    if (keyData.length === 0 || pri.length === 0 || pub.length === 0) {
      throw new Error('本机缺少钥匙或设备身份，先在手机上完成签发');
    }
    // 云端认的设备号就是登录时的 serialNo（Index.deviceId() 同源），
    // 之前这里读 'deviceId' 键恒为空 → 手表握手体比真车短 18 字节，车端不认会话。
    const dev: string = Store.str('serialNo', '');
    if (dev.length === 0) {
      throw new Error('本机缺少设备号（serialNo），先登录一次');
    }
    const pack: Record<string, string | number> = {
      'v': 1,
      'keyData': keyData,
      'pri': pri,
      'pub': pub,
      'phone': Store.str('phone', ''),
      'deviceId': dev,
      'carMac': Store.str('carMac', ''),
      'ts': Date.now()
    };
    return JSON.stringify(pack);
  }

  private totalBytes: number = 0;

  private split(json: string): void {
    const bytes = new util.TextEncoder().encodeInto(json);
    this.totalBytes = bytes.length;
    this.chunks = [];
    for (let i = 0; i < KS_CHUNKS; i++) {
      const start = i * KS_CHUNK;
      if (start >= bytes.length) {
        this.chunks.push(new Uint8Array(0));
        continue;
      }
      this.chunks.push(bytes.slice(start, Math.min(start + KS_CHUNK, bytes.length)));
    }
  }

  async start(): Promise<string> {
    this.stop();
    let json = '';
    try {
      json = this.buildPayload();
    } catch (e) {
      return (e as Error).message;
    }
    this.split(json);
    const total = this.totalBytes;
    this.stopped = false;

    const metaObj: Record<string, number> = { 'v': 1, 'len': total, 'n': KS_CHUNKS };
    const metaBytes = new util.TextEncoder().encodeInto(JSON.stringify(metaObj));

    const chars: ble.BLECharacteristic[] = [];
    chars.push({
      serviceUuid: KS_SERVICE,
      characteristicUuid: KS_META,
      characteristicValue: metaBytes.buffer as ArrayBuffer,
      descriptors: [],
      properties: { write: false, writeNoResponse: false, read: true, notify: false, indicate: false, broadcast: false },
      permissions: { read: true, write: false }
    });
    for (let i = 0; i < KS_CHUNKS; i++) {
      chars.push({
        serviceUuid: KS_SERVICE,
        characteristicUuid: ksChunkUuid(i),
        characteristicValue: this.chunks[i].buffer as ArrayBuffer,
        descriptors: [],
        properties: { write: false, writeNoResponse: false, read: true, notify: false, indicate: false, broadcast: false },
        permissions: { read: true, write: false }
      });
    }
    const service: ble.GattService = { serviceUuid: KS_SERVICE, isPrimary: true, characteristics: chars };

    const share: KeyShare = this;
    try {
      this.server = ble.createGattServer();
      this.server.on('characteristicRead', (req: ble.CharacteristicReadRequest) => {
        let value: Uint8Array = new Uint8Array(0);
        if (req.characteristicUuid === KS_META) {
          value = metaBytes;
        } else {
          for (let i = 0; i < KS_CHUNKS; i++) {
            if (req.characteristicUuid === ksChunkUuid(i)) {
              value = share.chunks[i];
              break;
            }
          }
        }
        const off: number = req.offset > 0 ? req.offset : 0;
        const body: Uint8Array = off < value.length ? value.slice(off) : new Uint8Array(0);
        const resp: ble.ServerResponse = {
          deviceId: req.deviceId,
          transId: req.transId,
          status: 0,
          offset: off,
          value: body.buffer as ArrayBuffer
        };
        try {
          share.server!.sendResponse(resp);
        } catch (e) {
          share.onLog('回应读取失败: ' + (e as Error).message);
        }
      });
      this.server.on('connectionStateChange', (st: ble.BLEConnectionChangeState) => {
        share.onLog(st.state === 2
          ? ('手表已连上（' + st.deviceId + '），正在读取…')
          : '连接断开');
      });
      this.server.addService(service);
      const setting: ble.AdvertiseSetting = { interval: 160, txPower: 1, connectable: true };
      // 广播包只有 31 字节：128 位 UUID 占 18 字节，再带设备名就超限
      // （18:15 实测报 The length of the advertising data exceeds the upper limit）
      const data: ble.AdvertiseData = {
        serviceUuids: [KS_SERVICE],
        manufactureData: [],
        serviceData: [],
        includeDeviceName: false,
        includeTxPower: false
      };
      ble.startAdvertising(setting, data);
      this.onLog('已开始广播，等手表来取（120 秒后自动关闭）');
      this.timer = setTimeout(() => {
        share.stop();
        share.onLog('已超时关闭');
      }, 120000);
      return '';
    } catch (e) {
      this.stop();
      return '广播失败: ' + (e as Error).message;
    }
  }

  stop(): void {
    if (this.timer >= 0) {
      clearTimeout(this.timer);
      this.timer = -1;
    }
    if (this.server !== null) {
      try {
        ble.stopAdvertising();
      } catch (e) {
        // 没在广播就算了
      }
      try {
        this.server.close();
      } catch (e) {
        // 已经关了就算了
      }
      this.server = null;
    }
    this.chunks = [];
  }
}
