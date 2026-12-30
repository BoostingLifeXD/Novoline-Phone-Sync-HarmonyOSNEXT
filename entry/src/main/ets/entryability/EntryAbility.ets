import UIAbility from '@ohos.app.ability.UIAbility';
import AbilityConstant from '@ohos.app.ability.AbilityConstant';
import Want from '@ohos.app.ability.Want';
import window from '@ohos.window';
import { SyncService } from '../service/SyncService';

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    // Start the sync server as soon as the app launches.
    SyncService.getInstance().start();
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    try {
      // Landscape orientation.
      const mainWindow = windowStage.getMainWindowSync();
      mainWindow.setPreferredOrientation(window.Orientation.LANDSCAPE);

      // Fill the whole screen (no white strip under the content).
      mainWindow.setWindowLayoutFullScreen(true);
      mainWindow.setWindowSystemBarEnable([]);
    } catch (e) {
      // window options are best effort
    }

    windowStage.loadContent('pages/Index', (err, data) => {
      if (err.code) {
        return;
      }
    });
  }

  onWindowStageDestroy(): void {
    // keep the service alive while the ability is alive
  }

  onDestroy(): void {
    SyncService.getInstance().stop();
  }
}
