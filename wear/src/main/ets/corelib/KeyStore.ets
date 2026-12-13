import { util } from '@kit.ArkTS';
import { asset } from '@kit.AssetStoreKit';
import { BusinessError } from '@kit.BasicServicesKit';

/**
 * 钥匙数据的加密存储（HarmonyOS Asset Store）
 *
 * 之前 keyData / deviceKey 存在普通 Storage（应用沙箱内明文）。Asset Store
 * 是系统级加密存储：内容由 TEE/密钥库保护，备份被拷走也读不到明文。
 * Storage 保留作回退——老用户升级上来时 Asset 里还没有数据，第一次读时迁移。
 *
 * 【2026-10-24 16:2x】上一版 add 静默失败（没有日志看不出来），这里把
 * BusinessError 的 code/message 全部回传给调用方打印；并且失败时做一次
 * 降级重试（去掉 DATA_LABEL、ACCESSIBILITY 用默认值）。
 */
export class KeyStore {
  /**
   * 写入（覆盖）。返回 ''表示成功，否则返回 "code: message" 便于日志定位
   */
  static async put(alias: string, secret: string): Promise<string> {
    const err1 = await KeyStore.tryAdd(alias, secret, true);
    if (err1 === '') {
      return '';
    }
    const err2 = await KeyStore.tryAdd(alias, secret, false);
    if (err2 === '') {
      return '';
    }
    return err1 + ' / 降级重试: ' + err2;
  }

  private static async tryAdd(alias: string, secret: string, rich: boolean): Promise<string> {
    try {
      await KeyStore.del(alias);
      const attrs: asset.AssetMap = new Map();
      attrs.set(asset.Tag.SECRET, new util.TextEncoder().encodeInto(secret));
      attrs.set(asset.Tag.ALIAS, new util.TextEncoder().encodeInto(alias));
      if (rich) {
        attrs.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_POWERED_ON);
        attrs.set(asset.Tag.DATA_LABEL_NORMAL_1, new util.TextEncoder().encodeInto('netal-key'));
      }
      await asset.add(attrs);
      return '';
    } catch (e) {
      const err = e as BusinessError;
      return (err.code === undefined ? '?' : err.code) + ': '
        + (err.message === undefined ? String(e) : err.message);
    }
  }

  /** 读取；返回 { secret, err }（secret 为空且 err 为空 = 还没有存过） */
  static async get(alias: string): Promise<string> {
    try {
      const query: asset.AssetMap = new Map();
      query.set(asset.Tag.ALIAS, new util.TextEncoder().encodeInto(alias));
      query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
      const res: asset.AssetMap[] = await asset.query(query);
      if (res.length === 0) {
        return '';
      }
      const secret = res[0].get(asset.Tag.SECRET) as Uint8Array;
      if (secret === undefined || secret === null) {
        return '';
      }
      return util.TextDecoder.create('utf-8').decodeToString(secret);
    } catch (e) {
      const err = e as BusinessError;
      // 24000002 = not found（正常：还没存过）
      if (err.code === 24000002) {
        return '';
      }
      throw new Error('asset.query ' + (err.code === undefined ? '?' : err.code)
        + ': ' + (err.message === undefined ? String(e) : err.message));
    }
  }

  static async del(alias: string): Promise<void> {
    try {
      const query: asset.AssetMap = new Map();
      query.set(asset.Tag.ALIAS, new util.TextEncoder().encodeInto(alias));
      await asset.remove(query);
    } catch (e) {
      // 不存在就算了
    }
  }
}
