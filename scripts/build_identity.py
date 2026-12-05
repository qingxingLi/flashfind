#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
打包身份与运行时校验 —— 从 `build_trial.py` 里搬出来的**纯函数**。

为什么要拆：这两条规则（正式版身份必须形如 1.2.3、包内必须有可执行的
MyNAS runtime）原来只写在 `build_trial.py` 里，行为正确与否只能靠 Swift 结构
测试去 grep 脚本源码。搬成纯函数后可以直接跑：见 `scripts/test_build_identity.py`。
"""
import os
import re
from pathlib import Path


def app_identity(info, release):
    """从 Info.plist 推交付身份：应用名、归档文件名主干、短版本、构建号。

    正式版与试用版共用这一处——「包名 == Info.plist 版本 == 磁盘版本」只在这里装配。
    """
    version = info['CFBundleShortVersionString']
    build_number = str(info['CFBundleVersion'])

    if release:
        # 正式版身份：短版本必须形如 1.0 或 1.0.0，且不得再带 trial 字样——
        # 防的是「改了版本号忘了把 -trial.N 摘掉」，那种包会被当成正式版发出去。
        if not re.fullmatch(r'\d+(\.\d+){1,2}', version) or not build_number.isdecimal():
            raise SystemExit('Unexpected release identity')
        # 应用名不带版本号：`闪寻.app`，与 CFBundleDisplayName 一致。
        app_name = info.get('CFBundleDisplayName') or '闪寻'
        return app_name, '%s-%s' % (app_name, version), version, build_number

    if not version.startswith('2.0.0-trial.') or not build_number.isdecimal():
        raise SystemExit('Unexpected trial identity')
    app_name = 'FlashFind-%s-build%s' % (version, build_number)
    return app_name, app_name, version, build_number


def verify_mynas_runtime(app):
    """确认包内 MyNAS runtime 存在且可执行；返回各组件权限位。"""
    modes = {}
    for component in ('bin/mynas-core', 'native/TrustHTTP'):
        path = Path(app) / 'Contents/Resources/MyNAS' / component
        if not path.is_file() or not os.access(path, os.X_OK):
            raise SystemExit('MyNAS runtime missing or not executable: ' + component)
        modes[component] = oct(path.stat().st_mode & 0o777)
    return modes
