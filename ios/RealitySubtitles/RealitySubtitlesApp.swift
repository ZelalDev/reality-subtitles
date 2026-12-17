//
//  RealitySubtitlesApp.swift
//  RealitySubtitles
//
//  Created by Zelal Aydın on 8.10.2026.
//

import SwiftUI

@main
struct RealitySubtitlesApp: App {
    init() {
        try? FileManager.default.removeItem(at: CaptionMovie.folder)
        do { try AudioRecorder.recover() }
        catch { NSLog("Geçici kayıtlar temizlenemedi.") }
    }

    var body: some Scene {
        WindowGroup {
            FirstExperience()
        }
    }
}
