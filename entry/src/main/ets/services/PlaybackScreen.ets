import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';

// The player and the rest of the app share one window. Serialize asynchronous
// writes so a late start cannot leave it awake after a pause or navigation.
class PlaybackScreen {
  private main?: window.Window;
  private foreground: boolean = false;
  private wanted: boolean = false;
  private pending: Promise<void> = Promise.resolve();
  private originalOrientation?: window.Orientation;
  private orientationPending: Promise<void> = Promise.resolve();
  private orientationRequest: number = 0;

  attach(main: window.Window): void {
    this.main = main;
    this.wanted = false;
    this.originalOrientation = undefined;
  }

  detach(): void {
    this.main = undefined;
    this.wanted = false;
    this.originalOrientation = undefined;
  }

  // The main window outlives the player. Capture its policy before the first
  // rotation and restore it only after any in-flight change has settled.
  setPlayerOrientation(mode?: window.Orientation): void {
    const main = this.main;
    if (!main) { return; }
    const request = ++this.orientationRequest;
    this.orientationPending = this.orientationPending.then(async () => {
      if (this.main !== main || request !== this.orientationRequest) { return; }
      try {
        if (mode !== undefined && this.originalOrientation === undefined) {
          this.originalOrientation = main.getPreferredOrientation();
        }
        const target = mode === undefined ? this.originalOrientation : mode;
        if (target === undefined) { return; }
        await main.setPreferredOrientation(target);
        if (mode === undefined && this.main === main) { this.originalOrientation = undefined; }
        hilog.info(0x0000, 'HGPlayback', 'orientation=%{public}d', target);
      } catch (e) {
        hilog.warn(0x0000, 'HGPlayback', 'Orientation change failed: %{public}s', (e as Error).message);
      }
    });
  }

  setForeground(visible: boolean): void {
    this.foreground = visible;
    if (!visible) { this.setPlaying(false); }
  }

  setPlaying(playing: boolean): void {
    const main = this.main;
    const keep = this.foreground && playing;
    if (!main || keep === this.wanted) { return; }
    this.wanted = keep;
    this.pending = this.pending.then(async () => {
      for (let attempt = 0; attempt < 2; attempt++) {
        if (this.main !== main || keep !== this.wanted) { return; }
        try {
          await main.setWindowKeepScreenOn(keep);
          hilog.info(0x0000, 'HGPlayback', 'keepScreenOn=%{public}s', keep.toString());
          return;
        } catch (e) {
          hilog.warn(0x0000, 'HGPlayback', 'Failed to change screen timeout policy: %{public}s', (e as Error).message);
        }
      }
      if (this.main === main && this.wanted === keep) { this.wanted = !keep; }
    });
  }
}

export const playbackScreen = new PlaybackScreen();
