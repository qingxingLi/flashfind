#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
`build_identity` 的行为测试（CI 里跑：`python3 scripts/test_build_identity.py`）。

这两条规则以前只有 Swift 结构测试去 grep `build_trial.py` 的源码：
「正式版身份必须形如 1.2.3」「包内必须有可执行的 MyNAS runtime」。
grep 只证明那行文字存在，不证明规则成立；这里直接调用函数。
"""
import os
import stat
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import build_identity  # noqa: E402


def expect_exit(fn, fragment):
    try:
        fn()
    except SystemExit as exc:
        assert fragment in str(exc), f"失败原因不对：{exc}"
        return
    raise AssertionError(f"应当以「{fragment}」失败，实际通过了")


def test_release_identity_accepts_clean_version():
    name, stem, version, build = build_identity.app_identity(
        {'CFBundleShortVersionString': '1.2.3', 'CFBundleVersion': '124', 'CFBundleDisplayName': '闪寻'},
        release=True)
    assert name == '闪寻' and stem == '闪寻-1.2.3' and version == '1.2.3' and build == '124'


def test_release_identity_rejects_trial_suffix():
    expect_exit(lambda: build_identity.app_identity(
        {'CFBundleShortVersionString': '1.2.3-trial.1', 'CFBundleVersion': '1'}, release=True),
        'Unexpected release identity')


def test_release_identity_rejects_non_decimal_build():
    expect_exit(lambda: build_identity.app_identity(
        {'CFBundleShortVersionString': '1.2.3', 'CFBundleVersion': 'abc'}, release=True),
        'Unexpected release identity')


def test_trial_identity_shape():
    name, stem, version, build = build_identity.app_identity(
        {'CFBundleShortVersionString': '2.0.0-trial.4', 'CFBundleVersion': '9'}, release=False)
    assert name == 'FlashFind-2.0.0-trial.4-build9' == stem


def test_runtime_guard_requires_executable_components():
    with tempfile.TemporaryDirectory() as tmp:
        app = Path(tmp)
        expect_exit(lambda: build_identity.verify_mynas_runtime(app), 'MyNAS runtime missing')
        for component in ('bin/mynas-core', 'native/TrustHTTP'):
            path = app / 'Contents/Resources/MyNAS' / component
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text('#!/bin/sh\n')
            path.chmod(path.stat().st_mode | stat.S_IXUSR)
        modes = build_identity.verify_mynas_runtime(app)
        assert set(modes) == {'bin/mynas-core', 'native/TrustHTTP'}
        assert all(int(v, 8) & stat.S_IXUSR for v in modes.values())


def main():
    tests = [v for k, v in sorted(globals().items()) if k.startswith('test_') and callable(v)]
    for test in tests:
        test()
        print('ok  ', test.__name__)
    print(f'通过 {len(tests)}，失败 0')


if __name__ == '__main__':
    main()
