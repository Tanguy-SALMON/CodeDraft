//
//  EditorTextView+Scaling.swift
//
//  CotEditor
//  https://coteditor.com
//
//  Created by 1024jp on 2016-07-10.
//
//  ---------------------------------------------------------------------------
//
//  © 2016-2025 1024jp
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//  https://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.
//

import AppKit

extension EditorTextView: TextSizeChanging {
    
    // MARK: View Methods
    
    /// Changes scale by pinch gesture.
    override func magnify(with event: NSEvent) {
        
        if event.phase.contains(.began) {
            self.deferredMagnification = 0
            self.initialMagnificationScale = self.scale
        }
        
        var scale = self.scale * (1 + event.magnification)
        
        // hold a bit at scale 1.0
        if (self.initialMagnificationScale > 1.0 && scale < 1.0) ||  // zoom-out
            (self.initialMagnificationScale <= 1.0 && scale >= 1.0)  // zoom-in
        {
            self.deferredMagnification += event.magnification
            if abs(self.deferredMagnification) > 0.4 {
                scale = self.scale + self.deferredMagnification / 2
                self.deferredMagnification = 0
                self.initialMagnificationScale = scale
            } else {
                scale = 1.0
            }
        }
        
        // sanitize final scale
        if event.phase.contains(.ended), abs(scale - 1.0) < 0.05 {
            scale = 1.0
        }
        
        guard scale != self.scale else { return }
        
        let center = self.convert(event.locationInWindow, from: nil)
        
        if scale == 1.0 {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
        }
        
        self.setScale(scale, centeredAt: center)
    }
    
    
    /// Resets scale by two-finger double tapping.
    override func smartMagnify(with event: NSEvent) {
        
        let scale = (self.scale == 1.0) ? 1.5 : 1.0
        let center = self.convert(event.locationInWindow, from: nil)
        
        self.setScale(scale, centeredAt: center)
    }
    
    
    /// Changes the text size by Command + scroll wheel.
    override func scrollWheel(with event: NSEvent) {

        // zoom only while the Command key is held; otherwise scroll normally
        guard event.modifierFlags.contains(.command) else {
            return super.scrollWheel(with: event)
        }

        let delta = event.hasPreciseScrollingDeltas
            ? event.scrollingDeltaY / 200   // trackpad (continuous points)
            : event.scrollingDeltaY / 30    // mouse wheel (discrete lines)

        guard delta != 0 else { return }

        // `scale` setter clamps to the valid magnification range, so large deltas are safe.
        let center = self.convert(event.locationInWindow, from: nil)
        self.setScale(self.scale * (1 + delta), centeredAt: center)
    }


    // MARK: Action Messages

    /// Increases the text size.
    @IBAction func biggerFont(_ sender: Any?) {
        
        self.setScaleKeepingVisibleArea(self.scale * 1.1)
    }
    
    
    /// Decreases the text size.
    @IBAction func smallerFont(_ sender: Any?) {
        
        self.setScaleKeepingVisibleArea(self.scale / 1.1)
    }
    
    
    /// Resets the text size to default.
    @IBAction func resetFont(_ sender: Any?) {
        
        self.setScaleKeepingVisibleArea(1.0)
    }
}
