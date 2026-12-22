import nativeMedia from 'libentry.so';
export class Media {
  private static port: number = 0;
  static url(upstream: string): string {
    if (Media.port === 0) { Media.port = nativeMedia.start(); }
    const route = /\.m3u8(?:[?#]|$)/i.test(upstream) ? 'hls' : 'seg';
    return 'http://127.0.0.1:' + Media.port + '/' + route + '?u=' + encodeURIComponent(upstream);
  }
}
