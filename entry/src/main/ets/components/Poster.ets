import { Covers } from '../services/Covers';
@Component
export struct Poster {
  @Prop url: string = '';
  @Prop sourceId: string = '';
  @State source: string = '';
  aboutToAppear(): void { this.load(); }
  private async load(): Promise<void> {
    try { this.source = await Covers.load(this.url, this.sourceId); } catch (_) { this.source = ''; }
  }
  build() {
    Stack() {
      Text('HG').fontSize(28).fontWeight(FontWeight.Bold).fontColor('#535760')
      if (this.source.length > 0) { Image(this.source).width('100%').height('100%').objectFit(ImageFit.Cover) }
    }.width('100%').aspectRatio(0.72).backgroundColor('#22252C').borderRadius(12).clip(true)
  }
}
