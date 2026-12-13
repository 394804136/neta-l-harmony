import { ble } from '@kit.ConnectivityKit';
import { util } from '@kit.ArkTS';
import { Store } from '../corelib/Store';

const KS_SERVICE: string = '0000A100-0000-1000-8000-00805F9B34FB';
const KS_META: string = '0000A101-0000-1000-8000-00805F9B34FB';
const KS_CHUNKS: number = 8;

function chunkUuid(i: number): string {
  const hex = (16 + i).toString(16).toUpperCase();
  return '0000A1' + (hex.length < 2 ? ('0' + hex) : hex) + '-0000-1000-8000-00805F9B34FB';
}

function same(a: string, b: string): boolean {
  return a.toUpperCase() === b.toUpperCase();
}

/** 手表从手机取一次钥匙：扫描手机的广播 → 连上 → 逐块读 → 落地到本地存储 */
export class KeyImporter {
  onLog: (m: string) => void = (m: string) => {};
  private client: ble.GattClientDevice | null = null;
  private scanning: boolean = false;

  private stopScan(): void {
    if (!this.scanning) {
      return;
    }
    this.scanning = false;
    try {
      ble.stopBLEScan();
    } catch (e) {
      // 已经停了
    }
  }

  private findPhone(): Promise<string> {
    return new Promise<string>((resolve, reject) => {
      let done = false;
      const finish = (id: string): void => {
        if (done) {
          return;
        }
        done = true;
        this.stopScan();
        resolve(id);
      };
      try {
        ble.on('BLEDeviceFind', (reports: Array<ble.ScanResult>) => {
          for (let i = 0; i < reports.length; i++) {
            const id: string = reports[i].deviceId;
            if (id !== undefined && id !== null && id.length > 0) {
              this.onLog('找到手机 ' + id);
              finish(id);
              return;
            }
          }
        });
        const filter: ble.ScanFilter = { serviceUuid: KS_SERVICE };
        const opt: ble.ScanOptions = {
          interval: 0,
          dutyMode: ble.ScanDuty.SCAN_MODE_LOW_LATENCY,
          matchMode: ble.MatchMode.MATCH_MODE_AGGRESSIVE
        };
        ble.startBLEScan([filter], opt);
        this.scanning = true;
        setTimeout(() => {
          if (!done) {
            done = true;
            this.stopScan();
            reject(new Error('没找到手机，确认手机停在「手表钥匙」页面'));
          }
        }, 15000);
      } catch (e) {
        reject(new Error('扫描失败: ' + (e as Error).message));
      }
    });
  }

  private connect(devId: string): Promise<void> {
    return new Promise<void>((resolve, reject) => {
      let done = false;
      try {
        this.client = ble.createGattClientDevice(devId);
        this.client.on('BLEConnectionStateChange', (st: ble.BLEConnectionChangeState) => {
          if (st.state === 2 && !done) {
            done = true;
            resolve();
          }
        });
        this.client.connect();
        setTimeout(() => {
          if (!done) {
            done = true;
            reject(new Error('连不上手机'));
          }
        }, 12000);
      } catch (e) {
        reject(new Error('连接异常: ' + (e as Error).message));
      }
    });
  }

  private async readAll(): Promise<Uint8Array[]> {
    const services: Array<ble.GattService> = await this.client!.getServices();
    let chars: Array<ble.BLECharacteristic> = [];
    for (let i = 0; i < services.length; i++) {
      if (same(services[i].serviceUuid, KS_SERVICE)) {
        chars = services[i].characteristics;
        break;
      }
    }
    if (chars.length === 0) {
      throw new Error('服务列表里没有钥匙服务');
    }
    const pick = (uuid: string): ble.BLECharacteristic | null => {
      for (let i = 0; i < chars.length; i++) {
        if (same(chars[i].characteristicUuid, uuid)) {
          return chars[i];
        }
      }
      return null;
    };
    const metaChr = pick(KS_META);
    if (metaChr === null) {
      throw new Error('缺少描述块');
    }
    const metaVal = await this.client!.readCharacteristicValue(metaChr);
    const metaText = new util.TextDecoder('utf-8').decodeToString(new Uint8Array(metaVal.characteristicValue));
    const meta = JSON.parse(metaText) as Record<string, number>;
    const n = meta['n'];
    if (n === undefined || n <= 0) {
      throw new Error('描述块无效');
    }
    const out: Uint8Array[] = [];
    for (let i = 0; i < n && i < KS_CHUNKS; i++) {
      const chr = pick(chunkUuid(i));
      if (chr === null) {
        throw new Error('缺少第 ' + (i + 1) + ' 块');
      }
      const v = await this.client!.readCharacteristicValue(chr);
      out.push(new Uint8Array(v.characteristicValue));
      this.onLog('已读第 ' + (i + 1) + '/' + n + ' 块');
    }
    return out;
  }

  async run(): Promise<string> {
    try {
      const devId = await this.findPhone();
      await this.connect(devId);
      this.onLog('已连接，开始读取');
      const parts = await this.readAll();
      let total = 0;
      for (let i = 0; i < parts.length; i++) {
        total += parts[i].length;
      }
      const buf = new Uint8Array(total);
      let off = 0;
      for (let i = 0; i < parts.length; i++) {
        buf.set(parts[i], off);
        off += parts[i].length;
      }
      const text = new util.TextDecoder('utf-8').decodeToString(buf);
      const pack = JSON.parse(text) as Record<string, string | number>;
      const keyData = pack['keyData'] as string;
      const pri = pack['pri'] as string;
      const pub = pack['pub'] as string;
      if (keyData.length === 0 || pri.length === 0 || pub.length === 0) {
        return '收到的数据不完整';
      }
      Store.setStr('keyData', keyData);
      Store.setStr('devicePriDer', pri);
      Store.setStr('devicePubDer', pub);
      Store.setStr('phone', pack['phone'] as string);
      Store.setStr('deviceId', pack['deviceId'] as string);
      Store.setStr('carMac', pack['carMac'] as string);
      this.onLog('钥匙已存到手表');
      return '';
    } catch (e) {
      return (e as Error).message;
    } finally {
      this.stopScan();
      if (this.client !== null) {
        try {
          this.client.disconnect();
          this.client.close();
        } catch (e) {
          // 已经断了
        }
        this.client = null;
      }
    }
  }
}
