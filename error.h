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

...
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
