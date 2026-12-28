// Notes for keys whose action is partly fixed. The inspector that listed a part's base and L1 slots beside the controller
// is gone (TASTE-501): the keys page's editing drawer shows these notes under the key's Global action.
import { t } from '../i18n'

export const fixedNotes: Record<string,string> = {
  l2: t('mapping.fixed.l2.hint'),
  r2: t('mapping.fixed.r2.hint'),
  r3: t('mapping.fixed.r3.hint'),
  touchpad: t('mapping.fixed.hold.hint'),
  home: t('mapping.fixed.home.hint'),
}
