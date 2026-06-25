//
//  DefaultSettings.swift
//
//  CotEditor
//  https://coteditor.com
//
//  Created by 1024jp on 2016-06-23.
//
//  ---------------------------------------------------------------------------
//
//  © 2004-2007 nakamuxu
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

import AppKit.NSFont
import Defaults
import StringUtils

struct DefaultSettings {

    static var defaults: [DefaultKeys: Any?] {

        [
            // General
            .quitAlwaysKeepsWindows: true,
            .noDocumentOnLaunchOption: NoDocumentOnLaunchOption.untitledDocument.rawValue,
            .keepInMenuBar: true,
            .enablesAutosaveInPlace: true,
            .documentConflictOption: DocumentConflictOption.revert.rawValue,
            .suppressesInconsistentLineEndingAlert: false,

            // Appearance
            .font: try? FontType.standard.systemFont().archivedData,
            .shouldAntialias: true,
            .ligature: true,
            .monospacedFont: try? FontType.monospaced.systemFont().archivedData,
            .monospacedShouldAntialias: true,
            .monospacedLigature: false,
            .lineHeight: 1.3,
            .documentAppearance: AppearanceMode.dark.rawValue,
            .windowAlpha: 1.0,
            .windowChrome: WindowChromeStyle.standard.rawValue,
            .windowVibrancyIntensity: 0.8,
            .windowFrameColor: nil,
            .showsEditorGrid: false,
            .editorGridEveryColumns: 10,
            .restoreLastPosition: true,
            .showsChangeMarkers: true,
            .highlightsManualEdits: false,
            .peeksChangedLines: false,
            .showsMinimap: true,
            .minimapWidth: 80,
            .minimapRendersText: false,
            .minimapShowsTitles: true,
            .editorGridColor: nil,
            .theme: "LSD Harmonic — Aurora",
            .pinsThemeAppearance: false,

            // Window
            .windowTabbing: -1,  // = Respect System Setting
            .showLineNumbers: true,
            .showInvisibles: false,
            .showInvisibleNewLine: true,
            .showInvisibleTab: true,
            .showInvisibleSpace: false,
            .showInvisibleWhitespaces: true,
            .showInvisibleControl: true,
            .showIndentGuides: false,
            .showPageGuide: false,
            .pageGuideColumn: 80,
            .highlightCurrentLine: false,
            .wrapLines: true,
            .enablesHangingIndent: true,
            .hangingIndentWidth: 0,
            .overscrollRate: 0,
            .showStatusBarLines: true,
            .showStatusBarChars: true,
            .showStatusBarWords: false,
            .showStatusBarLocation: true,
            .showStatusBarLine: true,
            .showStatusBarColumn: false,

            // Edit
            .autoExpandTab: false,
            .tabWidth: 4,
            .detectsIndentStyle: true,
            .autoIndent: true,
            .indentWithTabKey: false,
            .autoTrimsTrailingWhitespace: true,
            .trimsWhitespaceOnlyLines: false,
            .insertsCommentDelimitersAfterIndent: true,
            .appendsCommentSpacer: true,
            .autoLinkDetection: false,
            .highlightBraces: true,
            .highlightSelectionInstance: true,
            .selectionInstanceHighlightDelay: 0.5,

            // Mode
            .modes: [:],

            // Format
            .lineEndCharCode: 0,
            .encodingList: DefaultSettings.encodings.map(UInt.init),
            .encoding: String.Encoding.utf8.rawValue,
            .saveUTF8BOM: false,
            .referToEncodingTag: true,
            .syntax: "Plain Text",
            .hiddenSyntaxes: [],

            // Runner
            .runners: [[String: String]](),
            .runnersSeeded: false,
            .runnerTerminal: "automatic",

            // Reformat Code (Beautify)
            .formatIndentWidth: 2,
            .formatUseTabs: false,
            .formatPrintWidth: 100,
            .formatPreferProjectConfig: true,
            .formatCommandOverrides: [String: String](),

            // Markdown Preview
            .markdownOpensInReadingMode: false,

            // Favorites
            .favoriteFiles: [Data](),

            // text finder
            .findHistory: [String](),
            .replaceHistory: [String](),
            .findUsesRegularExpression: false,
            .findInSelection: false,
            .findIsWrap: true,
            .findMatchesFullWord: false,
            .findSearchesIncrementally: true,
            .findIgnoresCase: false,
            .findTextIsLiteralSearch: false,
            .findTextIgnoresDiacriticMarks: false,
            .findTextIgnoresWidth: false,
            .findRegexIsSingleline: false,
            .findRegexIsMultiline: true,
            .findRegexUsesUnicodeBoundaries: false,
            .findRegexUnescapesReplacementString: true,
            .findPreservesCase: false,
            .findInterpretsEscapes: false,
            .findInAllDocuments: false,
            .folderFindUsesRegularExpression: false,
            .folderFindIgnoresCase: false,
            .folderFindIncludesHiddenFiles: false,

            // Advanced Character Count
            .countUnit: CharacterCountOptions.CharacterUnit.graphemeCluster.rawValue,
            .countNormalizationForm: UnicodeNormalizationForm.nfc.rawValue,
            .countNormalizes: false,
            .countIgnoresNewlines: false,
            .countIgnoresWhitespaces: false,
            .countTreatsConsecutiveWhitespaceAsSingle: false,
            .countEncoding: String.Encoding.utf8.rawValue,

            // file browser
            .fileBrowserShowsHiddenFiles: false,

            // Outline inspector
            .outlineViewWrapsLines: false,
            .outlineViewFontSize: NSFont.smallSystemFontSize,

            // settings not in the Settings window
            .selectedInspectorPaneIndex: 0,
            .recentSyntaxNames: [String](),
            .showStatusBar: true,

            // hidden settings
            .largeFileAlertThreshold: 200 * pow(1024, 2),  // 200 MB
            .maximumRecentSyntaxCount: 6,

            // Quick Draft (PRP 33)
            .quickDraftHotKeyEnabled: true,
            // kVK_ANSI_N = 0x2D = 45
            .quickDraftHotKeyKeyCode: 45,
            // NSEvent.ModifierFlags: .option (524288) | .command (1048576) = 1572864  →  ⌥⌘N
            .quickDraftHotKeyModifiers: 1572864,
            .hotCornerEnabled: false,
            .hotCornerSide: ScreenCorner.bottomRight.rawValue,
        ]
    }


    private init() { }
}
