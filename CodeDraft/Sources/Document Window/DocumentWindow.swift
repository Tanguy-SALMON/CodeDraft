//
//  DocumentWindow.swift
//
//  CotEditor
//  https://coteditor.com
//
//  Created by 1024jp on 2014-10-31.
//
//  ---------------------------------------------------------------------------
//
//  © 2014-2026 1024jp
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
import Defaults
import Shortcut
import ControlUI

final class DocumentWindow: NSWindow {
    
    // MARK: Public Properties
    
    var contentBackgroundColor: NSColor = .controlBackgroundColor {

        didSet {
            guard contentBackgroundColor != oldValue else { return }
            if self.chromeStyle == .vibrancy {
                self.backgroundColor = contentBackgroundColor.withAlphaComponent(1.0 - self.vibrancyIntensity)
            } else if !self.isOpaque {
                self.applyBackgroundOpacity()
            }
        }
    }

    var chromeStyle: WindowChromeStyle = .standard {

        didSet {
            guard chromeStyle != oldValue else { return }
            self.applyChromeStyle()
        }
    }

    var frameColor: NSColor? {

        didSet {
            self.applyFrameColor()
        }
    }

    var vibrancyIntensity: Double = 0.8 {
        didSet {
            guard self.chromeStyle == .vibrancy else { return }
            self.backgroundColor = self.contentBackgroundColor.withAlphaComponent(1.0 - self.vibrancyIntensity)
        }
    }

    private var vibrancyView: NSVisualEffectView?
    private var frameColorView: NSView?
    
    @objc dynamic var backgroundAlpha: Double = 1.0 {
        
        didSet {
            backgroundAlpha.clamp(to: 0.2...1.0)
            
            guard
                !self.styleMask.contains(.fullScreen),
                backgroundAlpha != oldValue
            else { return }
            
            self.applyBackgroundOpacity()
        }
    }
    
    
    // MARK: Public Methods

    func applyChromeStyle() {

        switch self.chromeStyle {
            case .standard:
                self.titlebarAppearsTransparent = false
                self.titleVisibility = .visible
                self.removeVibrancy()

            case .transparentTitlebar:
                self.titlebarAppearsTransparent = true
                self.titleVisibility = .hidden
                self.removeVibrancy()

            case .vibrancy:
                self.titlebarAppearsTransparent = true
                self.titleVisibility = .hidden
                self.addVibrancy()
        }

        self.applyFrameColor()
    }


    func applyFrameColor() {

        switch self.chromeStyle {
            case .standard:
                self.removeFrameColorView()

            case .transparentTitlebar:
                if let color = self.frameColor {
                    self.addOrUpdateFrameColorView(color)
                } else {
                    self.removeFrameColorView()
                }

            case .vibrancy:
                // apply as a tint layer on top of the vibrancy view
                if let color = self.frameColor {
                    self.vibrancyView?.layer?.backgroundColor = color.withAlphaComponent(0.25).cgColor
                } else {
                    self.vibrancyView?.layer?.backgroundColor = nil
                }
        }
    }


    private func addOrUpdateFrameColorView(_ color: NSColor) {

        guard let contentView = self.contentView else { return }

        if self.frameColorView == nil {
            let v = NSView(frame: contentView.bounds)
            v.autoresizingMask = [.width, .height]
            v.wantsLayer = true
            contentView.addSubview(v, positioned: .below, relativeTo: contentView.subviews.first)
            self.frameColorView = v
        }

        self.frameColorView?.layer?.backgroundColor = color.cgColor
    }


    private func removeFrameColorView() {

        self.frameColorView?.removeFromSuperview()
        self.frameColorView = nil
    }


    private func addVibrancy() {

        guard self.vibrancyView == nil, let contentView = self.contentView else { return }
        let v = NSVisualEffectView(frame: contentView.bounds)
        v.autoresizingMask = [.width, .height]
        v.material = .sidebar
        v.blendingMode = .behindWindow
        v.state = .active
        v.wantsLayer = true
        contentView.addSubview(v, positioned: .below, relativeTo: contentView.subviews.first)
        self.vibrancyView = v
        self.isOpaque = false
        self.backgroundColor = self.contentBackgroundColor.withAlphaComponent(1.0 - self.vibrancyIntensity)
        self.applyFrameColor()
    }


    private func removeVibrancy() {

        self.vibrancyView?.removeFromSuperview()
        self.vibrancyView = nil
        self.removeFrameColorView()
        self.applyBackgroundOpacity()
    }


    /// Applies the current background opacity to the window.
    func applyBackgroundOpacity() {

        guard self.chromeStyle != .vibrancy else { return }

        let shouldBeOpaque = (self.backgroundAlpha == 1.0)
        
        if self.isOpaque != shouldBeOpaque {
            self.isOpaque = shouldBeOpaque
        }
        self.backgroundColor = shouldBeOpaque ? nil : self.contentBackgroundColor.withAlphaComponent(self.backgroundAlpha)
        
        self.invalidateShadow()
        self.contentView?.needsDisplay = true
    }
    
    
    // MARK: Window Methods
    
    override static var restorableStateKeyPaths: [String] {
        
        super.restorableStateKeyPaths + [#keyPath(backgroundAlpha), #keyPath(level)]
    }
    
    
    override static func allowedClasses(forRestorableStateKeyPath keyPath: String) -> [AnyClass] {
        
        switch keyPath {
            case #keyPath(backgroundAlpha), #keyPath(level):
                [NSNumber.self]
            default:
                super.allowedClasses(forRestorableStateKeyPath: keyPath)
        }
    }
    
    
    override var isOpaque: Bool {
        
        willSet { self.willChangeValue(for: \.isOpaque) }
        didSet { self.didChangeValue(for: \.isOpaque) }
    }
    
    
    // MARK: Actions
    
    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        
        switch item.action {
            case #selector(toggleKeepOnTop):
                (item as? any StatableItem)?.state = self.isFloating ? .on : .off
                
            default:
                break
        }
        
        return super.validateUserInterfaceItem(item)
    }
    
    
    /// Toggle the window level between normal and floating.
    @IBAction func toggleKeepOnTop(_ sender: Any?) {
        
        self.isFloating.toggle()
    }
    
    
    /// Adds the title-bar pin button (call once after the window is created). Mirrors the
    /// Window ▸ Keep on Top menu item, but always visible for discoverability.
    func installKeepOnTopButton() {

        let accessory = NSTitlebarAccessoryViewController()
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 32, height: 22))
        self.keepOnTopButton.frame = container.bounds
        self.keepOnTopButton.autoresizingMask = [.width, .height]
        container.addSubview(self.keepOnTopButton)
        accessory.view = container
        accessory.layoutAttribute = .right
        self.addTitlebarAccessoryViewController(accessory)
        self.updateKeepOnTopButton(isFloating: self.isFloating)
    }


    // MARK: Private Methods

    /// Pin button shown in the title bar; toggles the same action as the menu item.
    private lazy var keepOnTopButton: NSButton = {

        let button = NSButton(
            image: NSImage(systemSymbolName: "pin", accessibilityDescription: String(localized: "Keep on Top")) ?? NSImage(),
            target: self,
            action: #selector(toggleKeepOnTop))
        button.isBordered = false
        button.bezelStyle = .toolbar
        button.toolTip = String(localized: "Keep this window in front of other windows")
        button.setAccessibilityLabel(String(localized: "Keep on Top"))
        return button
    }()


    /// Reflects the floating state on the title-bar pin button (filled + accent when on).
    private func updateKeepOnTopButton(isFloating: Bool) {

        self.keepOnTopButton.image = NSImage(
            systemSymbolName: isFloating ? "pin.fill" : "pin",
            accessibilityDescription: String(localized: "Keep on Top"))
        self.keepOnTopButton.contentTintColor = isFloating ? .controlAccentColor : nil
    }


    /// Whether the window level is floating.
    private var isFloating: Bool {

        get { self.level == .floating }
        set {
            self.level = newValue ? .floating : .normal
            self.updateKeepOnTopButton(isFloating: newValue)
        }
    }
}


// MARK: Window Tabbing

extension DocumentWindow {
    
    /// The temporal tabbing preference (remember to set it to `nil` after use).
    static var tabbingPreference: NSWindow.UserTabbingPreference?
    
    
    // MARK: Window Methods
    
    override class var userTabbingPreference: NSWindow.UserTabbingPreference {
        
        if let tabbingPreference = self.tabbingPreference {
            return tabbingPreference
        }
        
        if let tabbingPreference = NSWindow.UserTabbingPreference(rawValue: UserDefaults.standard[.windowTabbing]), tabbingPreference.rawValue >= 0 {  // -1 obeys system setting
            return tabbingPreference
        }
        
        return super.userTabbingPreference
    }
    
    
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        
        guard !super.performKeyEquivalent(with: event) else { return true }
        
        // select tabbed window with `⌘-number` (`⌘9` for the last tab)
        if
            self.tabbingMode != .disallowed,
            let shortcut = Shortcut(keyDownEvent: event),
            shortcut.modifiers == [.command],
            let number = Int(shortcut.keyEquivalent), number > 0,
            let group = self.tabGroup,
            let window = (number == 9) ? group.windows.last : group.windows[safe: number - 1]  // 1-based to 0-based
        {
            // prefer existing shortcut that user might define
            guard NSApp.mainMenu?.performKeyEquivalent(with: event) != true else { return true }
            
            group.selectedWindow = window
            return true
        }
        
        return false
    }
}
