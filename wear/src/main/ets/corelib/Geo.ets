/**
 * 坐标系工具
 *
 * 【2026-10-29 20:0x 最终结论（把上一版改法回退了）】
 *   哪吒云端 / Traccar / 鸿蒙 geoLocationManager 给的都是 GPS 原始 WGS-84，
 *   国内地图（高德/腾讯/花瓣）和它们的逆地理接口只认 GCJ-02 → **必须转一次**。
 *   用户确认车实际停在**金牛宾馆大礼堂**：高德把「转过的那个坐标」画在那里，
 *   把「原样坐标」读成金牛宾馆西北 359 米的「易园-酣咏楼」——
 *   即转过的那一份才是对的，原样传给高德反而偏。
 *
 *   真正出错的是**服务端逆地理**（neta-parking-server.py）：它拿 WGS 直接去问高德，
 *   于是地址文字系统性偏 359 米，看起来像"App 里的地址和地图落点不是一个地方"。
 *   那边已改成先 wgs2gcj 再问高德（详见服务器里的同名注释）。
 */
export interface LatLon {
  lat: number;
  lon: number;
}

const A: number = 6378245.0;
const EE: number = 0.00669342162296594323;

function outOfChina(lat: number, lon: number): boolean {
  return (lon < 72.004 || lon > 137.8347 || lat < 0.8293 || lat > 55.8271);
}

function transformLat(x: number, y: number): number {
  let r = -100.0 + 2.0 * x + 3.0 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * Math.sqrt(Math.abs(x));
  r += (20.0 * Math.sin(6.0 * x * Math.PI) + 20.0 * Math.sin(2.0 * x * Math.PI)) * 2.0 / 3.0;
  r += (20.0 * Math.sin(y * Math.PI) + 40.0 * Math.sin(y / 3.0 * Math.PI)) * 2.0 / 3.0;
  r += (160.0 * Math.sin(y / 12.0 * Math.PI) + 320.0 * Math.sin(y * Math.PI / 30.0)) * 2.0 / 3.0;
  return r;
}

function transformLon(x: number, y: number): number {
  let r = 300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * Math.sqrt(Math.abs(x));
  r += (20.0 * Math.sin(6.0 * x * Math.PI) + 20.0 * Math.sin(2.0 * x * Math.PI)) * 2.0 / 3.0;
  r += (20.0 * Math.sin(x * Math.PI) + 40.0 * Math.sin(x / 3.0 * Math.PI)) * 2.0 / 3.0;
  r += (150.0 * Math.sin(x / 12.0 * Math.PI) + 300.0 * Math.sin(x / 30.0 * Math.PI)) * 2.0 / 3.0;
  return r;
}

/** WGS-84（GPS 原始）→ GCJ-02（国内地图） */
export function wgs84ToGcj02(lat: number, lon: number): LatLon {
  if (outOfChina(lat, lon)) {
    return { lat: lat, lon: lon };
  }
  let dLat = transformLat(lon - 105.0, lat - 35.0);
  let dLon = transformLon(lon - 105.0, lat - 35.0);
  const radLat = lat / 180.0 * Math.PI;
  let magic = Math.sin(radLat);
  magic = 1 - EE * magic * magic;
  const sqrtMagic = Math.sqrt(magic);
  dLat = (dLat * 180.0) / ((A * (1 - EE)) / (magic * sqrtMagic) * Math.PI);
  dLon = (dLon * 180.0) / (A / sqrtMagic * Math.cos(radLat) * Math.PI);
  return { lat: lat + dLat, lon: lon + dLon };
}

/** 两点距离（米） */
export function distanceMeters(lat1: number, lon1: number, lat2: number, lon2: number): number {
  const r = 6371000.0;
  const dLat = (lat2 - lat1) * Math.PI / 180.0;
  const dLon = (lon2 - lon1) * Math.PI / 180.0;
  const a = Math.sin(dLat / 2) * Math.sin(dLat / 2)
    + Math.cos(lat1 * Math.PI / 180.0) * Math.cos(lat2 * Math.PI / 180.0)
    * Math.sin(dLon / 2) * Math.sin(dLon / 2);
  return 2 * r * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
}
