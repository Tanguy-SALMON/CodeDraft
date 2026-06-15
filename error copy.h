-------------------------------------
Translated Report (Full Report Below)
-------------------------------------
Process:             CodeDraft [5242]
Path:                /Users/USER/*/CodeDraft.app/Contents/MacOS/CodeDraft
Identifier:          com.codedraft.CodeDraft
Version:             7.1.0-alpha (830)
Code Type:           ARM-64 (Native)
Role:                Foreground
Parent Process:      launchd [1]
Coalition:           com.codedraft.CodeDraft [41776]
User ID:             504

Date/Time:           2026-06-13 16:02:13.3633 +0700
Launch Time:         2026-06-13 15:57:37.0477 +0700
Hardware Model:      Mac14,2
OS Version:          macOS 26.3.1 (25D771280a)
Release Type:        User

Crash Reporter Key:  D4941F3A-8121-AE5A-802F-5739CF947F56
Incident Identifier: 399DD231-F5F4-428F-BEC6-933C1CFE4BF4

Sleep/Wake UUID:       F4E5D6FF-796F-4489-AFF0-99D5AB05FF59

Time Awake Since Boot: 510000 seconds
Time Since Wake:       33542 seconds

System Integrity Protection: enabled

Triggered by Thread: 0, Dispatch Queue: com.apple.main-thread

Exception Type:    EXC_BREAKPOINT (SIGTRAP)
Exception Codes:   0x0000000000000001, 0x0000000198b3a9d4

Termination Reason:  Namespace SIGNAL, Code 5, Trace/BPT trap: 5
Terminating Process: exc handler [5242]


Thread 0 Crashed::  Dispatch queue: com.apple.main-thread
0   libswiftCore.dylib            	       0x198b3a9d4 _assertionFailure(_:_:file:line:flags:) + 176
1   CodeDraft                     	       0x102dfc2d0 specialized DirectoryDocument.data(ofType:) + 92 (DirectoryDocument.swift:168) [inlined]
2   CodeDraft                     	       0x102dfc2d0 DirectoryDocument.data(ofType:) + 92 [inlined]
3   CodeDraft                     	       0x102dfc2d0 @objc DirectoryDocument.data(ofType:) + 152 (/<compiler-generated>:166)
4   AppKit                        	       0x18a10d888 -[NSDocument writeToURL:ofType:error:] + 680
5   AppKit                        	       0x18a10e2c8 -[NSDocument writeToURL:ofType:forSaveOperation:originalContentsURL:error:] + 408
6   AppKit                        	       0x18ab3be6c -[NSDocument(NSDocumentSaving) _writeSafelyToURL:ofType:forSaveOperation:forceTemporaryDirectory:error:] + 904
7   AppKit                        	       0x18a10e0c8 -[NSDocument writeSafelyToURL:ofType:forSaveOperation:error:] + 320
8   AppKit                        	       0x18ab49cb8 __85-[NSDocument(NSDocumentSaving) _saveToURL:ofType:forSaveOperation:completionHandler:]_block_invoke_2.440 + 284
9   AppKit                        	       0x18ab49aa4 __85-[NSDocument(NSDocumentSaving) _saveToURL:ofType:forSaveOperation:completionHandler:]_block_invoke.439 + 536
10  AppKit                        	       0x18ab47414 __85-[NSDocument(NSDocumentSaving) _saveToURL:ofType:forSaveOperation:completionHandler:]_block_invoke_3.372 + 1936
11  AppKit                        	       0x18ab4a2c4 __85-[NSDocument(NSDocumentSaving) _saveToURL:ofType:forSaveOperation:completionHandler:]_block_invoke_2.467 + 252
12  AppKit                        	       0x18a1ff804 -[NSDocument(NSDocumentSerializationAPIs) continueFileAccessUsingBlock:] + 220
13  AppKit                        	       0x18ab43f84 __119-[NSDocument(NSDocumentSaving) _fileCoordinator:asynchronouslyCoordinateReadingContentsAndWritingItemAtURL:byAccessor:]_block_invoke_2 + 176
14  AppKit                        	       0x18a169000 __62-[NSDocumentController(NSInternal) _onMainThreadInvokeWorker:]_block_invoke_3 + 184
15  CoreFoundation                	       0x18566a614 __CFRUNLOOP_IS_CALLING_OUT_TO_A_BLOCK__ + 28
16  CoreFoundation                	       0x18566a554 __CFRunLoopDoBlocks + 396
17  CoreFoundation                	       0x185669998 __CFRunLoopRun + 2356
18  CoreFoundation                	       0x185723f3c _CFRunLoopRunSpecificWithOptions + 532
19  HIToolbox                     	       0x1921d4790 RunCurrentEventLoopInMode + 316
20  HIToolbox                     	       0x1921d7ab8 ReceiveNextEventCommon + 488
21  HIToolbox                     	       0x192361b64 _BlockUntilNextEventMatchingListInMode + 48
22  AppKit                        	       0x189f86014 _DPSBlockUntilNextEventMatchingListInMode + 236
23  AppKit                        	       0x189a83e48 _DPSNextEvent + 588
24  AppKit                        	       0x18a54af08 -[NSApplication(NSEventRouting) _nextEventMatchingEventMask:untilDate:inMode:dequeue:] + 688
25  AppKit                        	       0x18a54ac14 -[NSApplication(NSEventRouting) nextEventMatchingMask:untilDate:inMode:dequeue:] + 72
26  AppKit                        	       0x189a7c780 -[NSApplication run] + 368
27  AppKit                        	       0x189a686dc NSApplicationMain + 880
28  CodeDraft                     	       0x102dd88f0 specialized static NSApplicationDelegate.main() + 24 [inlined]
29  CodeDraft                     	       0x102dd88f0 static AppDelegate.$main() + 24 (/<compiler-generated>:73) [inlined]
30  CodeDraft                     	       0x102dd88f0 main + 36
31  dyld                          	       0x185201d54 start + 7184

Thread 1:

Thread 2:: com.apple.NSEventThread
0   libsystem_kernel.dylib        	       0x185588c34 mach_msg2_trap + 8
1   libsystem_kernel.dylib        	       0x18559b028 mach_msg2_internal + 76
2   libsystem_kernel.dylib        	       0x18559198c mach_msg_overwrite + 484
3   libsystem_kernel.dylib        	       0x185588fb4 mach_msg + 24
4   CoreFoundation                	       0x18566abb0 __CFRunLoopServiceMachPort + 160
5   CoreFoundation                	       0x185669508 __CFRunLoopRun + 1188
6   CoreFoundation                	       0x185723f3c _CFRunLoopRunSpecificWithOptions + 532
7   AppKit                        	       0x189b13a34 _NSEventThread + 184
8   libsystem_pthread.dylib       	       0x1855cbc08 _pthread_start + 136
9   libsystem_pthread.dylib       	       0x1855c6ba8 thread_start + 8

Thread 3:

Thread 4::  Dispatch queue: com.apple.root.user-initiated-qos.cooperative
0   libsystem_kernel.dylib        	       0x185589908 read + 8
1   Foundation                    	       0x1876d0eec closure #1 in NSFileHandle.AsyncBytes.Iterator.init(file:) + 96
2   Foundation                    	       0x1876d21e9 partial apply for closure #1 in NSFileHandle.AsyncBytes.Iterator.init(file:) + 1
3   Foundation                    	       0x1876d05c9 _AsyncBytesBuffer.reloadBufferAndNext() + 1
4   Foundation                    	       0x18762b781 specialized AsyncLineSequence.AsyncIterator.next() + 1
5   Foundation                    	       0x187631d89 AsyncLineSequence.AsyncIterator.next() + 1
6   Foundation                    	       0x187632041 protocol witness for AsyncIteratorProtocol.next() in conformance AsyncLineSequence<A>.AsyncIterator + 1
7   libswift_Concurrency.dylib    	       0x284a0d4b9 <deduplicated_symbol> + 1
8   CodeDraft                     	       0x102eafee9 ClaudeService.runTurn(prompt:documentContext:workingDirectory:priorSessionID:continuation:) + 1 (ClaudeService.swift:125)
9   CodeDraft                     	       0x102eaecd5 closure #1 in closure #1 in ClaudeService.send(_:documentContext:workingDirectory:) + 1 (ClaudeService.swift:95)
10  CodeDraft                     	       0x102dde4f9 <deduplicated_symbol> + 1
11  CodeDraft                     	       0x102ff5471 <deduplicated_symbol> + 1
12  CodeDraft                     	       0x102dde4f9 <deduplicated_symbol> + 1
13  libswift_Concurrency.dylib    	       0x284a3f31d completeTaskWithClosure(swift::AsyncContext*, swift::SwiftError*) + 1

Thread 5:

Thread 6:

Thread 7:


Thread 0 crashed with ARM Thread State (64-bit):
    x0: 0x0000000b2c9c7398   x1: 0x0000000200000003   x2: 0xfffff0007fc00000   x3: 0x0000000000000001
    x4: 0x000000054ca48140   x5: 0x000000016d03c860   x6: 0x0000000000000079   x7: 0xfffff0003ffff800
    x8: 0xfffffffe00000000   x9: 0x0000000200000003  x10: 0x0000000000000003  x11: 0x0000000000000000
   x12: 0x0063e31e8087380c  x13: 0x0063d2f70087303c  x14: 0x0000000000073800  x15: 0x0000000000000013
   x16: 0x952d00054ca480c0  x17: 0x000000063d2f703c  x18: 0x0000000000000000  x19: 0x0000000b26d16940
   x20: 0x000000016d03ca10  x21: 0x4000000b26d16940  x22: 0x0000000b26cc2c00  x23: 0x00000001044838b8
   x24: 0x0000000000000004  x25: 0x0000000b29e358c0  x26: 0x0000000b26cc2e40  x27: 0x0000000b29e358c0
   x28: 0x0000000000000001   fp: 0x000000016d03c9f0   lr: 0x0000000198b3a9d4
    sp: 0x000000016d03c970   pc: 0x0000000198b3a9d4 cpsr: 0x60001000
   far: 0x0000000000000000  esr: 0xf2000001 (Breakpoint) brk 1

Binary Images:
       0x102dc0000 -        0x104433fff com.codedraft.CodeDraft (7.1.0-alpha) <586f321b-b169-3383-b9e4-615e5edfc458> /Users/USER/*/CodeDraft.app/Contents/MacOS/CodeDraft
       0x105f74000 -        0x105f7ffff libobjc-trampolines.dylib (*) <f26af954-d1f7-31aa-9981-1bad216149d9> /usr/lib/libobjc-trampolines.dylib
       0x11c2a8000 -        0x11ca6bfff com.apple.AGXMetalG14G (345.20.4) <28638ad3-9e33-37f0-9ecf-3b240eed51fa> /System/Library/Extensions/AGXMetalG14G.bundle/Contents/MacOS/AGXMetalG14G
       0x198a03000 -        0x198f916df libswiftCore.dylib (*) <ef17eaac-5e38-3d8f-9849-a68224788fa6> /usr/lib/swift/libswiftCore.dylib
       0x189a64000 -        0x18b1906ff com.apple.AppKit (6.9) <bf94fd49-283d-3c62-8cf0-0a49c21b6129> /System/Library/Frameworks/AppKit.framework/Versions/C/AppKit
       0x18560b000 -        0x185b542bf com.apple.CoreFoundation (6.9) <646518bb-a6e8-3da7-ab32-9d97bcbdc25d> /System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation
       0x192113000 -        0x19241627f com.apple.HIToolbox (2.1.1) <3c068ca7-e6a9-3e91-953a-b527a1892d05> /System/Library/Frameworks/Carbon.framework/Versions/A/Frameworks/HIToolbox.framework/Versions/A/HIToolbox
       0x1851f9000 -        0x185298713 dyld (*) <044cd67e-3a0a-3ca4-8bb3-a9687d5328fe> /usr/lib/dyld
               0x0 - 0xffffffffffffffff ??? (*) <00000000-0000-0000-0000-000000000000> ???
       0x185588000 -        0x1855c449f libsystem_kernel.dylib (*) <78ec33a6-6330-3836-8900-eb90836936e8> /usr/lib/system/libsystem_kernel.dylib
       0x1855c5000 -        0x1855d1acb libsystem_pthread.dylib (*) <0596a7b6-bce2-3f06-a2e8-3eaab5371ed8> /usr/lib/system/libsystem_pthread.dylib
       0x186e5e000 -        0x187e01c1f com.apple.Foundation (6.9) <187e7913-b154-30a7-8070-852767aac3cf> /System/Library/Frameworks/Foundation.framework/Versions/C/Foundation
       0x2849d2000 -        0x284a5b71f libswift_Concurrency.dylib (*) <9910770a-7fb2-36cc-8370-971a86578fd7> /usr/lib/swift/libswift_Concurrency.dylib

External Modification Summary:
  Calls made by other processes targeting this process:
    task_for_pid: 0
    thread_create: 0
    thread_set_state: 0
  Calls made by this process:
    task_for_pid: 0
    thread_create: 0
    thread_set_state: 0
  Calls made by all processes on this machine:
    task_for_pid: 1250656
    thread_create: 0
    thread_set_state: 0

VM Region Summary:
ReadOnly portion of Libraries: Total=1.8G resident=0K(0%) swapped_out_or_unallocated=1.8G(100%)
Writable regions: Total=239.1M written=753K(0%) resident=753K(0%) swapped_out=0K(0%) unallocated=238.4M(100%)

                                VIRTUAL   REGION
REGION TYPE                        SIZE    COUNT (non-coalesced)
===========                     =======  =======
.note.gnu.proper                    320        1
Accelerate framework               128K        1
Activity Tracing                   256K        1
AttributeGraph Data               1024K        1
CG image                          1152K       31
ColorSync                           48K        3
CoreAnimation                     6752K      229
CoreGraphics                        48K        3
CoreUI image data                 1008K        9
Foundation                          48K        2
Image IO                            32K        2
Kernel Alloc Once                   32K        1
MALLOC                           197.8M       45
MALLOC guard page                 3936K        4
STACK GUARD                       56.1M        8
Stack                             11.7M        8
VM_ALLOCATE                       12.3M       18
__AUTH                            5920K      655
__AUTH_CONST                      89.5M     1036
__CTF                               824        1
__DATA                            36.6M      986
__DATA_CONST                      33.2M     1044
__DATA_DIRTY                      8485K      893
__FONT_DATA                        2352        1
__INFO_FILTER                         8        1
__LINKEDIT                       606.3M        4
__LLVM_COV                        4784K        1
__OBJC_RO                         78.4M        1
__OBJC_RW                         2571K        1
__TEXT                             1.3G     1067
__TPRO_CONST                       128K        2
mapped file                      695.2M       82
page table in kernel               753K        1
shared memory                     9072K       17
===========                     =======  =======
TOTAL                              3.1G     6160


-----------
Full Report
-----------

{"app_name":"CodeDraft","timestamp":"2026-06-13 16:02:18.00 +0700","app_version":"7.1.0-alpha","slice_uuid":"586f321b-b169-3383-b9e4-615e5edfc458","build_version":"830","platform":1,"bundleID":"com.codedraft.CodeDraft","share_with_app_devs":1,"is_first_party":0,"bug_type":"309","os_version":"macOS 26.3.1 (25D771280a)","roots_installed":0,"name":"CodeDraft","incident_id":"399DD231-F5F4-428F-BEC6-933C1CFE4BF4"}
{
  "uptime" : 510000,
  "procRole" : "Foreground",
  "version" : 2,
  "userID" : 504,
  "deployVersion" : 210,
  "modelCode" : "Mac14,2",
  "coalitionID" : 41776,
  "osVersion" : {
    "train" : "macOS 26.3.1",
    "build" : "25D771280a",
    "releaseType" : "User"
  },
  "captureTime" : "2026-06-13 16:02:13.3633 +0700",
  "codeSigningMonitor" : 2,
  "incident" : "399DD231-F5F4-428F-BEC6-933C1CFE4BF4",
  "pid" : 5242,
  "translated" : false,
  "cpuType" : "ARM-64",
  "procLaunch" : "2026-06-13 15:57:37.0477 +0700",
  "procStartAbsTime" : 12417873481358,
  "procExitAbsTime" : 12424504629248,
  "procName" : "CodeDraft",
  "procPath" : "\/Users\/USER\/*\/CodeDraft.app\/Contents\/MacOS\/CodeDraft",
  "bundleInfo" : {"CFBundleShortVersionString":"7.1.0-alpha","CFBundleVersion":"830","CFBundleIdentifier":"com.codedraft.CodeDraft"},
  "storeInfo" : {"deviceIdentifierForVendor":"663DFB90-4ADF-55F7-AAD3-7517E6C50A9F","thirdParty":true},
  "parentProc" : "launchd",
  "parentPid" : 1,
  "coalitionName" : "com.codedraft.CodeDraft",
  "crashReporterKey" : "D4941F3A-8121-AE5A-802F-5739CF947F56",
  "appleIntelligenceStatus" : {"reasons":["notOptedIn","siriAssetIsNotReady","assetIsNotReady"],"state":"unavailable"},
  "developerMode" : 1,
  "bootProgressRegister" : "0x2f000000",
  "codeSigningID" : "com.codedraft.CodeDraft",
  "codeSigningTeamID" : "",
  "codeSigningFlags" : 570425857,
  "codeSigningValidationCategory" : 10,
  "codeSigningTrustLevel" : 4294967295,
  "codeSigningAuxiliaryInfo" : 0,
  "instructionByteStream" : {"beforePC":"IAAg1MEF+LfpAwC54gMDquMDBKrkAwWq5QMGquYDB6rnAwiqQgMAlA==","atPC":"IAAg1CgAgFKJEoBS6BMAuekHAPlIAIBS6AMAOSAbANAA0D2RIxsA8A=="},
  "bootSessionUUID" : "86257B7A-386F-44CD-A2D7-790541A7647E",
  "wakeTime" : 33542,
  "sleepWakeUUID" : "F4E5D6FF-796F-4489-AFF0-99D5AB05FF59",
  "sip" : "enabled",
  "exception" : {"codes":"0x0000000000000001, 0x0000000198b3a9d4","rawCodes":[1,6856878548],"type":"EXC_BREAKPOINT","signal":"SIGTRAP"},
  "termination" : {"flags":0,"code":5,"namespace":"SIGNAL","indicator":"Trace\/BPT trap: 5","byProc":"exc handler","byPid":5242},
  "os_fault" : {"process":"CodeDraft"},
  "extMods" : {"caller":{"thread_create":0,"thread_set_state":0,"task_for_pid":0},"system":{"thread_create":0,"thread_set_state":0,"task_for_pid":1250656},"targeted":{"thread_create":0,"thread_set_state":0,"task_for_pid":0},"warnings":0},
  "faultingThread" : 0,
  "threads" : [{"triggered":true,"id":22637459,"threadState":{"x":[{"value":47993090968},{"value":8589934595,"objc-selector":"Region:ignorePointsOutsideOfLayoutBounds:"},{"value":18446726483666796544},{"value":1},{"value":22760685888},{"value":6123931744},{"value":121},{"value":18446726482597246976},{"value":18446744065119617024},{"value":8589934595,"objc-selector":"Region:ignorePointsOutsideOfLayoutBounds:"},{"value":3},{"value":0},{"value":28115742839224332},{"value":28097981001969724},{"value":473088},{"value":19},{"value":10749247908363927744},{"value":26796322876},{"value":0},{"value":47895898432},{"value":6123932176},{"value":4611686066323286336},{"value":47895555072},{"value":4366809272,"symbolLocation":0,"symbol":"OBJC_CLASS_$__TtC9CodeDraft17DirectoryDocument"},{"value":4},{"value":47947405504},{"value":47895555648},{"value":47947405504},{"value":1}],"flavor":"ARM_THREAD_STATE64","lr":{"value":6856878548},"cpsr":{"value":1610616832},"fp":{"value":6123932144},"sp":{"value":6123932016},"esr":{"value":4060086273,"description":"(Breakpoint) brk 1"},"pc":{"value":6856878548,"matchesCrashFrame":1},"far":{"value":0}},"queue":"com.apple.main-thread","frames":[{"imageOffset":1276372,"symbol":"_assertionFailure(_:_:file:line:flags:)","symbolLocation":176,"imageIndex":3},{"symbol":"specialized DirectoryDocument.data(ofType:)","inline":true,"imageIndex":0,"imageOffset":246480,"symbolLocation":92,"sourceLine":168,"sourceFile":"DirectoryDocument.swift"},{"imageOffset":246480,"sourceFile":"\/<compiler-generated>","symbol":"DirectoryDocument.data(ofType:)","imageIndex":0,"symbolLocation":92,"inline":true},{"imageOffset":246480,"sourceLine":166,"sourceFile":"\/<compiler-generated>","symbol":"@objc DirectoryDocument.data(ofType:)","imageIndex":0,"symbolLocation":152},{"imageOffset":6985864,"symbol":"-[NSDocument writeToURL:ofType:error:]","symbolLocation":680,"imageIndex":4},{"imageOffset":6988488,"symbol":"-[NSDocument writeToURL:ofType:forSaveOperation:originalContentsURL:error:]","symbolLocation":408,"imageIndex":4},{"imageOffset":17661548,"symbol":"-[NSDocument(NSDocumentSaving) _writeSafelyToURL:ofType:forSaveOperation:forceTemporaryDirectory:error:]","symbolLocation":904,"imageIndex":4},{"imageOffset":6987976,"symbol":"-[NSDocument writeSafelyToURL:ofType:forSaveOperation:error:]","symbolLocation":320,"imageIndex":4},{"imageOffset":17718456,"symbol":"__85-[NSDocument(NSDocumentSaving) _saveToURL:ofType:forSaveOperation:completionHandler:]_block_invoke_2.440","symbolLocation":284,"imageIndex":4},{"imageOffset":17717924,"symbol":"__85-[NSDocument(NSDocumentSaving) _saveToURL:ofType:forSaveOperation:completionHandler:]_block_invoke.439","symbolLocation":536,"imageIndex":4},{"imageOffset":17708052,"symbol":"__85-[NSDocument(NSDocumentSaving) _saveToURL:ofType:forSaveOperation:completionHandler:]_block_invoke_3.372","symbolLocation":1936,"imageIndex":4},{"imageOffset":17720004,"symbol":"__85-[NSDocument(NSDocumentSaving) _saveToURL:ofType:forSaveOperation:completionHandler:]_block_invoke_2.467","symbolLocation":252,"imageIndex":4},{"imageOffset":7976964,"symbol":"-[NSDocument(NSDocumentSerializationAPIs) continueFileAccessUsingBlock:]","symbolLocation":220,"imageIndex":4},{"imageOffset":17694596,"symbol":"__119-[NSDocument(NSDocumentSaving) _fileCoordinator:asynchronouslyCoordinateReadingContentsAndWritingItemAtURL:byAccessor:]_block_invoke_2","symbolLocation":176,"imageIndex":4},{"imageOffset":7360512,"symbol":"__62-[NSDocumentController(NSInternal) _onMainThreadInvokeWorker:]_block_invoke_3","symbolLocation":184,"imageIndex":4},{"imageOffset":390676,"symbol":"__CFRUNLOOP_IS_CALLING_OUT_TO_A_BLOCK__","symbolLocation":28,"imageIndex":5},{"imageOffset":390484,"symbol":"__CFRunLoopDoBlocks","symbolLocation":396,"imageIndex":5},{"imageOffset":387480,"symbol":"__CFRunLoopRun","symbolLocation":2356,"imageIndex":5},{"imageOffset":1150780,"symbol":"_CFRunLoopRunSpecificWithOptions","symbolLocation":532,"imageIndex":5},{"imageOffset":792464,"symbol":"RunCurrentEventLoopInMode","symbolLocation":316,"imageIndex":6},{"imageOffset":805560,"symbol":"ReceiveNextEventCommon","symbolLocation":488,"imageIndex":6},{"imageOffset":2419556,"symbol":"_BlockUntilNextEventMatchingListInMode","symbolLocation":48,"imageIndex":6},{"imageOffset":5382164,"symbol":"_DPSBlockUntilNextEventMatchingListInMode","symbolLocation":236,"imageIndex":4},{"imageOffset":130632,"symbol":"_DPSNextEvent","symbolLocation":588,"imageIndex":4},{"imageOffset":11431688,"symbol":"-[NSApplication(NSEventRouting) _nextEventMatchingEventMask:untilDate:inMode:dequeue:]","symbolLocation":688,"imageIndex":4},{"imageOffset":11430932,"symbol":"-[NSApplication(NSEventRouting) nextEventMatchingMask:untilDate:inMode:dequeue:]","symbolLocation":72,"imageIndex":4},{"imageOffset":100224,"symbol":"-[NSApplication run]","symbolLocation":368,"imageIndex":4},{"imageOffset":18140,"symbol":"NSApplicationMain","symbolLocation":880,"imageIndex":4},{"imageOffset":100592,"sourceFile":"AppDelegate.swift","symbol":"specialized static NSApplicationDelegate.main()","imageIndex":0,"symbolLocation":24,"inline":true},{"symbol":"static AppDelegate.$main()","inline":true,"imageIndex":0,"imageOffset":100592,"symbolLocation":24,"sourceLine":73,"sourceFile":"\/<compiler-generated>"},{"imageOffset":100592,"sourceFile":"AppDelegate.swift","symbol":"main","symbolLocation":36,"imageIndex":0},{"imageOffset":36180,"symbol":"start","symbolLocation":7184,"imageIndex":7}]},{"id":22637563,"frames":[],"threadState":{"x":[{"value":6125072384},{"value":5123},{"value":6124535808},{"value":0},{"value":409604},{"value":18446744073709551615},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0}],"flavor":"ARM_THREAD_STATE64","lr":{"value":0},"cpsr":{"value":4096},"fp":{"value":0},"sp":{"value":6125072384},"esr":{"value":1442840704,"description":"(Syscall)"},"pc":{"value":6532393876},"far":{"value":0}}},{"id":22637572,"name":"com.apple.NSEventThread","threadState":{"x":[{"value":268451845},{"value":21592279046},{"value":8589934592,"objc-selector":"ingRegion:ignorePointsOutsideOfLayoutBounds:"},{"value":131954280235008},{"value":0},{"value":131954280235008},{"value":2},{"value":4294967295},{"value":0},{"value":17179869184},{"value":0},{"value":2},{"value":0},{"value":0},{"value":30723},{"value":0},{"value":18446744073709551569},{"value":8370067160},{"value":0},{"value":4294967295},{"value":2},{"value":131954280235008},{"value":0},{"value":131954280235008},{"value":6126215304},{"value":8589934592,"objc-selector":"ingRegion:ignorePointsOutsideOfLayoutBounds:"},{"value":21592279046},{"value":18446744073709550527},{"value":4412409862}],"flavor":"ARM_THREAD_STATE64","lr":{"value":6532214824},"cpsr":{"value":4096},"fp":{"value":6126215152},"sp":{"value":6126215072},"esr":{"value":1442840704,"description":"(Syscall)"},"pc":{"value":6532140084},"far":{"value":0}},"frames":[{"imageOffset":3124,"symbol":"mach_msg2_trap","symbolLocation":8,"imageIndex":9},{"imageOffset":77864,"symbol":"mach_msg2_internal","symbolLocation":76,"imageIndex":9},{"imageOffset":39308,"symbol":"mach_msg_overwrite","symbolLocation":484,"imageIndex":9},{"imageOffset":4020,"symbol":"mach_msg","symbolLocation":24,"imageIndex":9},{"imageOffset":392112,"symbol":"__CFRunLoopServiceMachPort","symbolLocation":160,"imageIndex":5},{"imageOffset":386312,"symbol":"__CFRunLoopRun","symbolLocation":1188,"imageIndex":5},{"imageOffset":1150780,"symbol":"_CFRunLoopRunSpecificWithOptions","symbolLocation":532,"imageIndex":5},{"imageOffset":719412,"symbol":"_NSEventThread","symbolLocation":184,"imageIndex":4},{"imageOffset":27656,"symbol":"_pthread_start","symbolLocation":136,"imageIndex":10},{"imageOffset":7080,"symbol":"thread_start","symbolLocation":8,"imageIndex":10}]},{"id":22640977,"frames":[],"threadState":{"x":[{"value":6127366144},{"value":101683},{"value":6126829568},{"value":0},{"value":409604},{"value":18446744073709551615},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0}],"flavor":"ARM_THREAD_STATE64","lr":{"value":0},"cpsr":{"value":4096},"fp":{"value":0},"sp":{"value":6127366144},"esr":{"value":1442840704,"description":"(Syscall)"},"pc":{"value":6532393876},"far":{"value":0}}},{"id":22641547,"threadState":{"x":[{"value":4},{"value":0},{"value":20447},{"value":0},{"value":0},{"value":0},{"value":1},{"value":1},{"value":20480},{"value":47920627712},{"value":0},{"value":20480},{"value":47895966216},{"value":18228591020805405962},{"value":17363899892350270730},{"value":47895281664},{"value":3},{"value":8370069432},{"value":0},{"value":47884123776},{"value":47884123776},{"value":47895294192},{"value":47895294000},{"value":0},{"value":1759},{"value":6124499168},{"value":0},{"value":0},{"value":3}],"flavor":"ARM_THREAD_STATE64","lr":{"value":6567038700},"cpsr":{"value":1610616832},"fp":{"value":6124498208},"sp":{"value":6124498112},"esr":{"value":1442840704,"description":"(Syscall)"},"pc":{"value":6532143368},"far":{"value":0}},"queue":"com.apple.root.user-initiated-qos.cooperative","frames":[{"imageOffset":6408,"symbol":"read","symbolLocation":8,"imageIndex":9},{"imageOffset":8859372,"symbol":"closure #1 in NSFileHandle.AsyncBytes.Iterator.init(file:)","symbolLocation":96,"imageIndex":11},{"imageOffset":8864233,"symbol":"partial apply for closure #1 in NSFileHandle.AsyncBytes.Iterator.init(file:)","symbolLocation":1,"imageIndex":11},{"imageOffset":8857033,"symbol":"_AsyncBytesBuffer.reloadBufferAndNext()","symbolLocation":1,"imageIndex":11},{"imageOffset":8181633,"symbol":"specialized AsyncLineSequence.AsyncIterator.next()","symbolLocation":1,"imageIndex":11},{"imageOffset":8207753,"symbol":"AsyncLineSequence.AsyncIterator.next()","symbolLocation":1,"imageIndex":11},{"imageOffset":8208449,"symbol":"protocol witness for AsyncIteratorProtocol.next() in conformance AsyncLineSequence<A>.AsyncIterator","symbolLocation":1,"imageIndex":11},{"imageOffset":242873,"symbol":"<deduplicated_symbol>","symbolLocation":1,"imageIndex":12},{"imageOffset":982761,"sourceLine":125,"sourceFile":"ClaudeService.swift","symbol":"ClaudeService.runTurn(prompt:documentContext:workingDirectory:priorSessionID:continuation:)","imageIndex":0,"symbolLocation":1},{"imageOffset":978133,"sourceLine":95,"sourceFile":"ClaudeService.swift","symbol":"closure #1 in closure #1 in ClaudeService.send(_:documentContext:workingDirectory:)","imageIndex":0,"symbolLocation":1},{"imageOffset":124153,"symbol":"<deduplicated_symbol>","symbolLocation":1,"imageIndex":0},{"imageOffset":2315377,"symbol":"<deduplicated_symbol>","symbolLocation":1,"imageIndex":0},{"imageOffset":124153,"symbol":"<deduplicated_symbol>","symbolLocation":1,"imageIndex":0},{"imageOffset":447261,"symbol":"completeTaskWithClosure(swift::AsyncContext*, swift::SwiftError*)","symbolLocation":1,"imageIndex":12}]},{"id":22641761,"frames":[],"threadState":{"x":[{"value":6129086464},{"value":105775},{"value":6128549888},{"value":0},{"value":409604},{"value":18446744073709551615},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0}],"flavor":"ARM_THREAD_STATE64","lr":{"value":0},"cpsr":{"value":4096},"fp":{"value":0},"sp":{"value":6129086464},"esr":{"value":1442840704,"description":"(Syscall)"},"pc":{"value":6532393876},"far":{"value":0}}},{"id":22643646,"frames":[],"threadState":{"x":[{"value":6125645824},{"value":137071},{"value":6125109248},{"value":0},{"value":409604},{"value":18446744073709551615},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0}],"flavor":"ARM_THREAD_STATE64","lr":{"value":0},"cpsr":{"value":4096},"fp":{"value":0},"sp":{"value":6125645824},"esr":{"value":1442840704,"description":"(Syscall)"},"pc":{"value":6532393876},"far":{"value":0}}},{"id":22643647,"frames":[],"threadState":{"x":[{"value":6126792704},{"value":0},{"value":6126256128},{"value":0},{"value":278532},{"value":18446744073709551615},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0},{"value":0}],"flavor":"ARM_THREAD_STATE64","lr":{"value":0},"cpsr":{"value":4096},"fp":{"value":0},"sp":{"value":6126792704},"esr":{"value":0},"pc":{"value":6532393876},"far":{"value":0}}}],
  "usedImages" : [
  {
    "source" : "P",
    "arch" : "arm64",
    "base" : 4342939648,
    "CFBundleShortVersionString" : "7.1.0-alpha",
    "CFBundleIdentifier" : "com.codedraft.CodeDraft",
    "size" : 23543808,
    "uuid" : "586f321b-b169-3383-b9e4-615e5edfc458",
    "path" : "\/Users\/USER\/*\/CodeDraft.app\/Contents\/MacOS\/CodeDraft",
    "name" : "CodeDraft",
    "CFBundleVersion" : "830"
  },
  {
    "source" : "P",
    "arch" : "arm64e",
    "base" : 4395057152,
    "size" : 49152,
    "uuid" : "f26af954-d1f7-31aa-9981-1bad216149d9",
    "path" : "\/usr\/lib\/libobjc-trampolines.dylib",
    "name" : "libobjc-trampolines.dylib"
  },
  {
    "source" : "P",
    "arch" : "arm64e",
    "base" : 4767514624,
    "CFBundleShortVersionString" : "345.20.4",
    "CFBundleIdentifier" : "com.apple.AGXMetalG14G",
    "size" : 8142848,
    "uuid" : "28638ad3-9e33-37f0-9ecf-3b240eed51fa",
    "path" : "\/System\/Library\/Extensions\/AGXMetalG14G.bundle\/Contents\/MacOS\/AGXMetalG14G",
    "name" : "AGXMetalG14G",
    "CFBundleVersion" : "345.20.4"
  },
  {
    "source" : "P",
    "arch" : "arm64e",
    "base" : 6855602176,
    "size" : 5826272,
    "uuid" : "ef17eaac-5e38-3d8f-9849-a68224788fa6",
    "path" : "\/usr\/lib\/swift\/libswiftCore.dylib",
    "name" : "libswiftCore.dylib"
  },
  {
    "source" : "P",
    "arch" : "arm64e",
    "base" : 6604341248,
    "CFBundleShortVersionString" : "6.9",
    "CFBundleIdentifier" : "com.apple.AppKit",
    "size" : 24299264,
    "uuid" : "bf94fd49-283d-3c62-8cf0-0a49c21b6129",
    "path" : "\/System\/Library\/Frameworks\/AppKit.framework\/Versions\/C\/AppKit",
    "name" : "AppKit",
    "CFBundleVersion" : "2685.40.108"
  },
  {
    "source" : "P",
    "arch" : "arm64e",
    "base" : 6532673536,
    "CFBundleShortVersionString" : "6.9",
    "CFBundleIdentifier" : "com.apple.CoreFoundation",
    "size" : 5542592,
    "uuid" : "646518bb-a6e8-3da7-ab32-9d97bcbdc25d",
    "path" : "\/System\/Library\/Frameworks\/CoreFoundation.framework\/Versions\/A\/CoreFoundation",
    "name" : "CoreFoundation",
    "CFBundleVersion" : "4302"
  },
  {
    "source" : "P",
    "arch" : "arm64e",
    "base" : 6745567232,
    "CFBundleShortVersionString" : "2.1.1",
    "CFBundleIdentifier" : "com.apple.HIToolbox",
    "size" : 3158656,
    "uuid" : "3c068ca7-e6a9-3e91-953a-b527a1892d05",
    "path" : "\/System\/Library\/Frameworks\/Carbon.framework\/Versions\/A\/Frameworks\/HIToolbox.framework\/Versions\/A\/HIToolbox",
    "name" : "HIToolbox"
  },
  {
    "source" : "P",
    "arch" : "arm64e",
    "base" : 6528405504,
    "size" : 653076,
    "uuid" : "044cd67e-3a0a-3ca4-8bb3-a9687d5328fe",
    "path" : "\/usr\/lib\/dyld",
    "name" : "dyld"
  },
  {
    "size" : 0,
    "source" : "A",
    "base" : 0,
    "uuid" : "00000000-0000-0000-0000-000000000000"
  },
  {
    "source" : "P",
    "arch" : "arm64e",
    "base" : 6532136960,
    "size" : 246944,
    "uuid" : "78ec33a6-6330-3836-8900-eb90836936e8",
    "path" : "\/usr\/lib\/system\/libsystem_kernel.dylib",
    "name" : "libsystem_kernel.dylib"
  },
  {
    "source" : "P",
    "arch" : "arm64e",
    "base" : 6532386816,
    "size" : 51916,
    "uuid" : "0596a7b6-bce2-3f06-a2e8-3eaab5371ed8",
    "path" : "\/usr\/lib\/system\/libsystem_pthread.dylib",
    "name" : "libsystem_pthread.dylib"
  },
  {
    "source" : "P",
    "arch" : "arm64e",
    "base" : 6558179328,
    "CFBundleShortVersionString" : "6.9",
    "CFBundleIdentifier" : "com.apple.Foundation",
    "size" : 16399392,
    "uuid" : "187e7913-b154-30a7-8070-852767aac3cf",
    "path" : "\/System\/Library\/Frameworks\/Foundation.framework\/Versions\/C\/Foundation",
    "name" : "Foundation",
    "CFBundleVersion" : "4302"
  },
  {
    "source" : "P",
    "arch" : "arm64e",
    "base" : 10814824448,
    "size" : 562976,
    "uuid" : "9910770a-7fb2-36cc-8370-971a86578fd7",
    "path" : "\/usr\/lib\/swift\/libswift_Concurrency.dylib",
    "name" : "libswift_Concurrency.dylib"
  }
],
  "sharedCache" : {
  "base" : 6527320064,
  "size" : 5820792832,
  "uuid" : "f3e3cb1b-1c09-3cc5-ad72-f0800f1f475f"
},
  "vmSummary" : "ReadOnly portion of Libraries: Total=1.8G resident=0K(0%) swapped_out_or_unallocated=1.8G(100%)\nWritable regions: Total=239.1M written=753K(0%) resident=753K(0%) swapped_out=0K(0%) unallocated=238.4M(100%)\n\n                                VIRTUAL   REGION \nREGION TYPE                        SIZE    COUNT (non-coalesced) \n===========                     =======  ======= \n.note.gnu.proper                    320        1 \nAccelerate framework               128K        1 \nActivity Tracing                   256K        1 \nAttributeGraph Data               1024K        1 \nCG image                          1152K       31 \nColorSync                           48K        3 \nCoreAnimation                     6752K      229 \nCoreGraphics                        48K        3 \nCoreUI image data                 1008K        9 \nFoundation                          48K        2 \nImage IO                            32K        2 \nKernel Alloc Once                   32K        1 \nMALLOC                           197.8M       45 \nMALLOC guard page                 3936K        4 \nSTACK GUARD                       56.1M        8 \nStack                             11.7M        8 \nVM_ALLOCATE                       12.3M       18 \n__AUTH                            5920K      655 \n__AUTH_CONST                      89.5M     1036 \n__CTF                               824        1 \n__DATA                            36.6M      986 \n__DATA_CONST                      33.2M     1044 \n__DATA_DIRTY                      8485K      893 \n__FONT_DATA                        2352        1 \n__INFO_FILTER                         8        1 \n__LINKEDIT                       606.3M        4 \n__LLVM_COV                        4784K        1 \n__OBJC_RO                         78.4M        1 \n__OBJC_RW                         2571K        1 \n__TEXT                             1.3G     1067 \n__TPRO_CONST                       128K        2 \nmapped file                      695.2M       82 \npage table in kernel               753K        1 \nshared memory                     9072K       17 \n===========                     =======  ======= \nTOTAL                              3.1G     6160 \n",
  "legacyInfo" : {
  "threadTriggered" : {
    "queue" : "com.apple.main-thread"
  }
},
  "logWritingSignature" : "87f73b4a9dbd90d426dd24cf19cce5e5bd9ce523",
  "bug_type" : "309",
  "roots_installed" : 0,
  "trmStatus" : 1,
  "trialInfo" : {
  "rollouts" : [
    {
      "rolloutId" : "661464ecda55e5192b100804",
      "factorPackIds" : [

      ],
      "deploymentId" : 240000005
    },
    {
      "rolloutId" : "6246d6a916a70b047e454124",
      "factorPackIds" : [

      ],
      "deploymentId" : 240000010
    }
  ],
  "experiments" : [

  ]
}
}

Model: Mac14,2, BootROM 13822.81.10, proc 8:4:4:0 processors, 16 GB, SMC
Graphics: Apple M2, Apple M2, Built-In
Display: Color LCD, 2560 x 1664 Retina, Main, MirrorOff, Online
Display: Smart M70D, 5120 x 2880 (5K/UHD+ - Ultra High Definition Plus), MirrorOff, Online
Memory Module: LPDDR5, Hynix
AirPort: spairport_wireless_card_type_wifi (0x14E4, 0x4387), wl0: Dec  6 2025 00:29:24 version 20.131.5.0.8.7.216 FWID 01-a22d1730
IO80211_driverkit-1540.16 "IO80211_driverkit-1540.16" Jan 27 2026 21:02:00
AirPort:
Bluetooth: Version (null), 0 services, 0 devices, 0 incoming serial ports
Network Service: Wi-Fi, AirPort, en0
Thunderbolt Bus: MacBook Air, Apple Inc.
Thunderbolt Bus: MacBook Air, Apple Inc.
