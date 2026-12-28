// TASTE-704: docs/ui-rules.md §文字 — an error says what happened and what to do. A key ending in `.error` reads as one
// when it has a next step in it: a verb that sends the reader somewhere (改、换、重试、打开、检查、先…). A sentence
// that only names a code, a status or a limit does not.

/** Words that carry a next step. Only the sentence's own words count, not the `{values}` put into it. */
const nextStep = /请|再试|重试|再存|再贴|检查|打开|改|换|先|去|到|可以|需要|确认|选|删|填|装|连|插|授权|允许|重新|稍后|等|不用|更新|重启/

/** A frame: no words of its own, only `{values}` and punctuation (「{field}：{reason}」). Its parts say what to do. */
export const isFrame = (text: string) => !/[\p{L}\p{N}]/u.test(text.replace(/\{[^}]*\}/g, ''))
/** Whether an error's text says what to do next (a frame passes it through from its parts). */
export const hasNextStep = (text: string) => isFrame(text) || nextStep.test(text.replace(/\{[^}]*\}/g, ''))

/** The keys the rule covers: what an error in the interface or from the app says. */
export const isError = (key: string) => key.endsWith('.error')
