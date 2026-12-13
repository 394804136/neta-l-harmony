import { cryptoFramework } from '@kit.CryptoArchitectureKit';

/**
 * 设备身份密钥 —— 对齐 Android 端 p050q0/t.java
 * EC P-256（NID_X9_62_prime256v1），签名 SHA256withECDSA，输出 ASN.1 DER。
 *
 * Android 版放在 AndroidKeyStore 里不可导出；鸿蒙首版先做成应用沙箱内的软密钥
 * （PKCS#8 DER 存 preferences），后续可平滑切到 HUKS。
 */
export class DeviceKey {
  private pri: cryptoFramework.PriKey;
  private pub: cryptoFramework.PubKey;
  private priDerBytes: Uint8Array;
  private pubDerBytes: Uint8Array;

  private constructor(pri: cryptoFramework.PriKey, pub: cryptoFramework.PubKey,
    priDer: Uint8Array, pubDer: Uint8Array) {
    this.pri = pri;
    this.pub = pub;
    this.priDerBytes = priDer;
    this.pubDerBytes = pubDer;
  }

  static async generate(): Promise<DeviceKey> {
    const gen = cryptoFramework.createAsyKeyGenerator('ECC256');
    const kp = await gen.generateKeyPair();
    return new DeviceKey(kp.priKey, kp.pubKey, kp.priKey.getEncoded().data, kp.pubKey.getEncoded().data);
  }

  /**
   * 从 PKCS#8 私钥 + X.509 公钥恢复。
   *
   * 真机上 `convertKey(null, pri)` 不会顺手推导公钥（`kp.pubKey` 是 undefined），
   * 所以公钥必须自己存一份、两个都传进去。load() 那条“从私钥推导公钥”的路在 OpenHarmony 上走不通，
   * 只留作兜底。
   */
  static async loadPair(priDer: Uint8Array, pubDer: Uint8Array): Promise<DeviceKey> {
    const gen = cryptoFramework.createAsyKeyGenerator('ECC256');
    const kp = await gen.convertKey({ data: pubDer }, { data: priDer });
    if (kp.pubKey === undefined || kp.priKey === undefined) {
      throw new Error('convertKey 没有同时还原出公私钥');
    }
    return new DeviceKey(kp.priKey, kp.pubKey, priDer, pubDer);
  }

  /** 从 PKCS#8 DER 恢复（公钥由私钥推导）—— 真机上通常拿不到 pubKey，优先用 loadPair */
  static async load(priDer: Uint8Array): Promise<DeviceKey> {
    const gen = cryptoFramework.createAsyKeyGenerator('ECC256');
    const kp = await gen.convertKey(null, { data: priDer });
    if (kp.pubKey === undefined) {
      throw new Error('无法从私钥推导公钥');
    }
    return new DeviceKey(kp.priKey, kp.pubKey, priDer, kp.pubKey.getEncoded().data);
  }

  /** X.509 SubjectPublicKeyInfo DER，云端 / 车端都用这个格式 */
  get pubDer(): Uint8Array {
    return this.pubDerBytes;
  }

  get priDer(): Uint8Array {
    return this.priDerBytes;
  }

  async signDer(data: Uint8Array): Promise<Uint8Array> {
    const signer = cryptoFramework.createSign('ECC256|SHA256');
    await signer.init(this.pri);
    const sig = await signer.sign({ data: data });
    return sig.data;
  }

  /** 车端公钥验签（KEY_DATA.vehiclePubkey 是 Base64(X.509 DER)） */
  static async verify(pubDer: Uint8Array, data: Uint8Array, sig: Uint8Array): Promise<boolean> {
    const gen = cryptoFramework.createAsyKeyGenerator('ECC256');
    const kp = await gen.convertKey({ data: pubDer }, null);
    const verifier = cryptoFramework.createVerify('ECC256|SHA256');
    await verifier.init(kp.pubKey);
    return await verifier.verify({ data: data }, { data: sig });
  }
}
