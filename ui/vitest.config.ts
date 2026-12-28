import { defineConfig } from 'vitest/config'
import react from '@vitejs/plugin-react'

// test-slim: a jsdom window costs ~0.4 s of CPU per file. Files that touch no DOM run in plain node, with only the
// language set (no DOM setup). A new test file goes to jsdom unless it is listed here.
const nodeFiles = [
    '../browser-extension/tests/ds_bridge.test.js',
    '../browser-extension/tests/ds_pick_overlay_icons.test.js',
    '../browser-extension/tests/pick_direction_cases.test.js',
    '../browser-extension/tests/vimium_frontend_enable.test.js',
    'src/bindings.test.ts',
    'src/core/animationSettle.test.ts',
    'src/core/attitude.test.ts',
    'src/core/callouts.test.ts',
    'src/core/changes.test.ts',
    'src/core/combos.test.ts',
    'src/core/controllerMaterials.test.ts',
    'src/core/controllerPlacement.test.ts',
    'src/core/controllerSurfaces.test.ts',
    'src/core/controllerVisualState.test.ts',
    'src/core/dualsenseFlat.test.ts',
    'src/core/dualsenseParts.test.ts',
    'src/core/dualsenseRoles.test.ts',
    'src/core/feels.test.ts',
    'src/core/keyPlans.test.ts',
    'src/core/macosKeyCodes.test.ts',
    'src/core/markdownPreview.test.ts',
    'src/core/profileEntries.test.ts',
    'src/core/profiles.test.ts',
    'src/core/rebase.test.ts',
    'src/core/sceneTeardown.test.ts',
    'src/core/sceneView.test.ts',
    'src/core/stageMaterials.test.ts',
    'src/core/stickMotion.test.ts',
    'src/core/wheel.test.ts',
    'src/haptics/model.test.ts',
    'src/i18n/english.test.ts',
    'src/i18n/i18n.test.ts',
    'src/lab/dice/physics.test.ts',
    'src/lab/dice/rules.test.ts',
    'src/lab/dice/view.test.ts',
    'src/lab/scene.test.ts',
    'src/lab/tracker.test.ts',
    'src/notices/notices.test.ts',
    'src/preview/keyFacts.test.ts',
    'src/rules/dictionary.test.ts',
    'src/rules/empty.test.ts',
    'src/rules/errors.test.ts',
    'src/rules/hints.test.ts',
    'src/rules/motions.test.ts',
    'src/rules/ownColors.test.ts',
    'src/rules/rules.test.ts',
    'src/rules/stage.test.ts',
    'src/rules/style.test.ts',
    'src/rules/checks/checks.test.ts',
    'src/rules/checks/shape.test.ts',
    'src/rules/words.test.ts',
    'src/shell/windowLayout.test.ts',
    'src/theme/current.test.ts',
    'src/theme/theme.test.ts',
    'src/triggers/calibration.edges.test.ts',
    'src/triggers/calibration.test.ts',
    'src/triggers/curves.test.ts',
    'src/triggers/dsControl.test.ts',
    'src/triggers/effects.more.test.ts',
    'src/triggers/effects.test.ts',
    'src/wheel/edit.test.ts',
    'src/wheel/wheels.test.ts',
    'src/workshop/parts/edit.test.ts',
]

const windows = process.platform === 'win32'

export default defineConfig({ plugins: [react()], server: { fs: { allow: ['..'] } }, test: {
  // Threads start faster than forks. The node files share a worker's modules (nothing in them keeps state between files);
  // jsdom files keep a window and module graph each: tried shared, pages left state behind and runs hung.
  pool: 'threads',
  // Only a hung test should run into this: the checks compile Swift at the same time.
  // The Windows laptop (14 cores, 6 fast; 16 GB) runs a theme page test 5 to 10 times slower under the full suite than
  // alone, and more workers than cores only add memory: one per core there, and twice the room before a test is hung.
  testTimeout: windows ? 60_000 : 30_000,
  ...(windows ? { maxWorkers: 14 } : {}),
  projects: [
    { extends: true, test: { name: 'node', environment: 'node', isolate: false, setupFiles: ['./src/test/language.ts'], include: nodeFiles } },
    { extends: true, test: { name: 'dom', environment: 'jsdom', setupFiles: ['./src/test/language.ts', './src/test/setup.ts'],
      // TSK-VIMIUM: the browser extension's own logic is tested here too (it has no build of its own).
      include: ['src/**/*.test.{ts,tsx}', '../browser-extension/tests/**/*.test.js'], exclude: nodeFiles } },
  ],
} })
