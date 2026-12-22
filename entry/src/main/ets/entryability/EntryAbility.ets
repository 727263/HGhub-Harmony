import { UIAbility, ConfigurationConstant } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { Library } from '../services/Library';
import { Plugins } from '../services/Plugins';
import { ProxyConfig } from '../services/ProxyConfig';
import { playbackScreen } from '../services/PlaybackScreen';
export default class EntryAbility extends UIAbility {
  onForeground(): void { playbackScreen.setForeground(true); ProxyConfig.refreshNetwork(); }
  onBackground(): void { playbackScreen.setForeground(false); }
  onWindowStageDestroy(): void { ProxyConfig.unwatchNetwork(); playbackScreen.detach(); }

  async onWindowStageCreate(stage: window.WindowStage): Promise<void> {
    const main = stage.getMainWindowSync();
    playbackScreen.attach(main);
    this.context.getApplicationContext().setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_DARK);
    await Library.init(this.context);
    Plugins.init(this.context.filesDir);
    await ProxyConfig.restore();
    ProxyConfig.watchNetwork();
    await stage.loadContent('pages/Index');
    main.setWindowBackgroundColor('#101114');
    await main.setWindowLayoutFullScreen(false);
    await main.setWindowSystemBarProperties({
      statusBarColor: '#101114', navigationBarColor: '#101114',
      statusBarContentColor: '#F3F4F6', navigationBarContentColor: '#F3F4F6'
    });
  }
}
