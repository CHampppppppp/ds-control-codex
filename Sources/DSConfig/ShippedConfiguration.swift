// ShippedConfiguration.swift — the Global configuration a new install starts with, and what 恢复默认 goes back to.
//
// The maintainer's own Global setup (2026-11-17, C 块验收), shipped with the app. `Configuration.builtIn` stays the
// factory table: saved files keep holding only their differences from it, so a macro deleted from this seed stays
// deleted. Each app's Profile, the trash and the edit times are not part of it.

import Foundation

extension Configuration {
    package static let shippedJSON = #"""
{
  "macros": {
    "dictation_toggle": {
      "keys": {
        "mac": [
          "AltRight"
        ],
        "win": [
          "AltRight",
          "Space"
        ]
      }
    },
    "user:打开 GitHub 页面": {
      "steps": [
        {
          "open": "github.com"
        }
      ]
    }
  },
  "parameters": {
    "comboWindow": 0.1,
    "idleSleepMinutes": 30,
    "touchpadAcceleration": 1,
    "touchpadSensitivity": 0.5
  },
  "schemaVersion": 1,
  "triggers": {
    "chord:l1+r1": "aida_toggle",
    "chord:r1+circle": "user:打开 GitHub 页面",
    "chord:r1+square": "user:打开 GitHub 页面",
    "double:r1": "memo_record",
    "double:touchpad": "dictation_toggle",
    "tap:touchpadLeft": "mouse_left",
    "tap:touchpadRight": "mouse_right"
  }
}
"""#
    /// Checked by the same validator as any file; a broken seed is a build mistake, caught by the tests.
    package static let shipped:Configuration = (try? validated(Data(shippedJSON.utf8))) ?? .builtIn
}
