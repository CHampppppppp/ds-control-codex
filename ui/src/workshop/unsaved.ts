// TB-01 · The one question for leaving Workshop with unsaved work: it names every tool that has some, in the bar's
// order (「语音剪辑、音圈改了没保存，放弃修改？」). A tool reports itself through `WorkshopContext.changed`, under its own
// label or a name it gives (TB-03: an unsaved theme).
import { t } from '../i18n'

export const unsavedQuestion = (tools: readonly string[]): string =>
  t('workshop.unsaved.question', { tool: tools.join(t('list.separator.label')) })
