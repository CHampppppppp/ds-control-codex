// TASTE-703: assertions are written in the source language, whatever this machine says (jsdom says en-US) or how
// complete `en.json` is. This runs before setup.ts, whose imports already build text at load (module constants), so
// the language is set before any of them are evaluated.
import { setLanguage, sourceLanguage } from '../i18n'
setLanguage(sourceLanguage)
