import { formBindingData, FormExtensionAbility, formProvider } from '@kit.FormKit';
import { Want } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';

const STORE = 'neta_form';

/** 卡片是独立进程，拿不到蓝牙会话；它只负责显示最后一次车况 + 点一下把 App 拉起来 */
export default class WearFormAbility extends FormExtensionAbility {
  private async remember(ctx: Context, id: string): Promise<void> {
    try {
      const p = await preferences.getPreferences(ctx, STORE);
      const raw = await p.get('ids', '') as string;
      const list: string[] = raw.length > 0 ? raw.split(',') : [];
      if (list.indexOf(id) < 0) {
        list.push(id);
        await p.put('ids', list.join(','));
        await p.flush();
      }
    } catch (e) {
      hilog.warn(0x0000, 'netaWear', 'remember form fail');
    }
  }

  onAddForm(want: Want): formBindingData.FormBindingData {
    const id = want.parameters !== undefined ? (want.parameters['ohos.extra.param.key.form_identity'] as string) : '';
    if (id !== undefined && id.length > 0) {
      this.remember(this.context, id);
    }
    const data: Record<string, string> = {
      'title': '哪吒钥匙',
      'hint': '点一下进车控'
    };
    return formBindingData.createFormBindingData(data);
  }

  onFormEvent(formId: string, message: string): void {
    hilog.info(0x0000, 'netaWear', 'form event %{public}s', message);
  }
}
