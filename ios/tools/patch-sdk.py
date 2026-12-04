#!/usr/bin/env python3
"""Theos's iPhoneOS10.3.sdk library stubs list only what every architecture
shares, so linking armv7 (iOS 6) misses functions iOS 6 has but arm64
doesn't. This adds them back, as one more export section for 32-bit
(armv7, armv7s, i386) in each stub:

- libobjc: objc_msgSend_stret and friends (structs returned on the stack)
- libcompiler_rt: 64-bit integer math and conversions on a 32-bit CPU
- libunwind: the SjLj exception functions 32-bit ARM uses for @try

Safe to run again. Usage: python3 tools/patch-sdk.py [path to the SDK]"""
import os
import sys

sdk = sys.argv[1] if len(sys.argv) > 1 else os.path.join(
    os.path.expanduser(os.environ.get('THEOS', '~/theos')), 'sdks', 'iPhoneOS10.3.sdk')

PATCHES = {
    'usr/lib/libobjc.A.tbd': [
        '_objc_msgSendSuper2_stret', '_objc_msgSendSuper_stret', '_objc_msgSend_stret',
        '_objc_msgSend_stret_debug', '_objc_msgSendSuper2_stret_debug',
        '_method_invoke_stret', '_objc_msgForward_stret',
    ],
    'usr/lib/system/libcompiler_rt.tbd': [
        '___ashldi3', '___ashrdi3', '___lshrdi3', '___muldi3', '___divdi3', '___moddi3',
        '___udivdi3', '___umoddi3', '___udivmoddi4', '___negdi2', '___cmpdi2', '___ucmpdi2',
        '___clzdi2', '___ctzdi2', '___popcountdi2', '___floatdidf', '___floatdisf',
        '___floatundidf', '___floatundisf', '___fixdfdi', '___fixsfdi', '___fixunsdfdi',
        '___fixunssfdi', '___divsi3', '___modsi3', '___udivsi3', '___umodsi3',
    ],
    # @try / @catch: 32-bit ARM unwinds with setjmp/longjmp (SjLj)
    'usr/lib/system/libunwind.tbd': [
        '__Unwind_SjLj_Register', '__Unwind_SjLj_Unregister', '__Unwind_SjLj_Resume',
        '__Unwind_SjLj_RaiseException', '__Unwind_SjLj_ForcedUnwind',
        '__Unwind_SjLj_Resume_or_Rethrow',
    ],
}
SECTION = '  - archs:                [ armv7, armv7s, i386 ]  # retrogram: 32-bit'

for rel, symbols in PATCHES.items():
    path = os.path.join(sdk, rel)
    text = open(path).read()
    # Patched before (also by an older version of this script): start again
    # from the original sections.
    for mark in (SECTION, '  - archs:                [ armv7, armv7s, i386 ]  # retrogram: 32-bit stret'):
        if mark in text:
            text = text[:text.index(mark)] + '...\n'
            break
    text = text.rstrip()
    assert text.endswith('...'), 'unexpected stub format: ' + path
    block = SECTION + '\n    symbols:              [ ' + ', '.join(symbols) + ' ]\n'
    open(path, 'w').write(text[:-3] + block + '...\n')
    print('patched:', path)
