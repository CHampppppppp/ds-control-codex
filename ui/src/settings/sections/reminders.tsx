import type { SettingsSection } from '../registry'
import { ParameterRows } from '../ParameterCard'
import { SettingRows } from '../SettingRows'

// TASTE-513: what every alarm shares (gap, lead, volume). The alarms themselves are the 提醒 page's list (RemindersPanel);
// this group opens from its last row, 通用.
export const section: SettingsSection = {
  id: 'reminders', tab: 'reminders', column: 'left', order: 10, wide: true,
  render: model => <ParameterRows model={model} group="alarms" exclude={['standReminderMinutes', 'waterReminderMinutes', 'workdayStart', 'workdayEnd']}
    extra={<SettingRows model={model} prefixes={['reminders.gapSeconds', 'reminders.leadSeconds']} />} />,
}
