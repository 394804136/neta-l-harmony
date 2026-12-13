import { http } from '@kit.NetworkKit';
import { deviceInfo } from '@kit.BasicServicesKit';

const HOSTS: string[] = [
  'https://neta.example.com:10845',
  'http://192.168.1.10:2999'
];
const TOKEN: string = 'CHANGE_ME_BACKUP_TOKEN';

/** 手表日志上传：走公网 10845，和 cfg.json 同一条路，不需要在家里 WiFi 下 */
export class WatchLog {
  static async upload(text: string, name: string): Promise<string> {
    for (let i = 0; i < HOSTS.length; i++) {
      const req = http.createHttp();
      try {
        const r = await req.request(HOSTS[i] + '/log?name=' + encodeURIComponent(name), {
          method: http.RequestMethod.POST,
          header: {
            'Content-Type': 'text/plain; charset=utf-8',
            'X-Backup-Token': TOKEN
          },
          extraData: text,
          connectTimeout: 8000,
          readTimeout: 20000,
          expectDataType: http.HttpDataType.STRING,
          addressFamily: http.AddressFamily.ONLY_V4
        });
        if (r.responseCode === 200) {
          return String(r.result);
        }
      } catch (e) {
        // 换下一个地址
      } finally {
        req.destroy();
      }
    }
    return '';
  }

  static async autoUpload(text: string): Promise<boolean> {
    const tags = deviceInfo.productModel.split(' ').join('_');
    const r = await WatchLog.upload(text, 'watch-' + tags);
    return r.length > 0;
  }
}
