#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""截图文件名规范化：英文标签 + 连续编号 + 紧凑选择器 key。

用法：
  shots_normalize.py slug --label "<标签>" [--key "<key>"] [--ts a.ts ...]
  shots_normalize.py dir <目录> [--ts a.ts ...] [--dry-run]

规则：<NN>-<label>[-<key>].png
  label 全英文（CJK 通过应用 .ts 反查英文源串，翻不出来就丢掉该 token）
  key   只保留必要的选择器：r01（第 1 行）/ g02（第 2 组）/ c03（第 3 个分类）/ menu-view
"""
import argparse
import hashlib
import os
import re
import sys

CJK = re.compile(r'[\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff]')


def norm_key(text):
    """只留字母数字，用于跨标点/空格匹配（藏文、维文的译文和文件名里的写法常不一致）"""
    return ''.join(c for c in text if c.isalnum()).lower()

# 只描述"抓法"、目录已经表达了的词，一律不进文件名
FILLER = [
    '示例', '展开', '行选中', '翻译', '整屏抓', '带阴影圆角', '带标题栏', '悬停气泡',
    '右键菜单', '对话框', '子菜单', '标题栏菜单', '标题栏', '详情', '更多', '选中',
    '环境变量', '自动', '浅色', '深色', '第', '条', '个核', '个', '核', '与', '及', '的',
]

# 字典里查不到、但值得保留固定英文的短语（app .ts 里没有对应源串的那些）
ALIAS = {
    '三档对比': 'theme_compare',
    '整页入图': 'fullpage',
    '临时qm覆盖': 'debug_qm',
    '整语言切换': 'full_lang',
    '消息通知': 'notifications',
    '系统防护': 'system_protection',
    '设置对话框': 'settings',
    '标题栏菜单': 'titlebar_menu',
    '视图子菜单': 'view_submenu',
    '左列表': 'left_list',
    '带阴影圆角': 'shadow_rounded',
}


def load_dict(ts_files):
    d = {}
    for path in ts_files:
        try:
            text = open(path, encoding='utf-8', errors='ignore').read()
        except OSError:
            continue
        for src, tr in re.findall(r'<source>(.*?)</source>\s*<translation[^>]*>(.*?)</translation>',
                                  text, re.S):
            src, tr = src.strip(), tr.strip()
            if tr and not tr.isascii() and src:   # 藏语/维语等非 ASCII 译文也要能反查
                d.setdefault(norm_key(tr), src)
    return d


def en_of(token, d):
    """把单个 token 变成英文：整串命中字典 → 逐字子串命中 → 原样（仅 ASCII）"""
    if token.isascii():
        return token
    key = norm_key(token)
    if key in d:
        return d[key]
    if token in ALIAS:
        return ALIAS[token]
    # 长词优先的子串替换
    for k in sorted(d, key=len, reverse=True):
        if k and k in key:
            key = key.replace(k, d[k])
            break
    return key if key.isascii() else ''


def slugify(text, d):
    text = text.strip()
    for f in FILLER:
        text = text.replace(f, ' ')
    text = text.replace('+', ' ').replace('/', ' ').replace('_', ' ')

    # 先按"整串"匹配字典：藏/维等语言的译文含空格标点，被文件名拆开后逐词匹配不上
    whole = norm_key(text)
    if whole and whole in d:
        return re.sub(r'_+', '_', re.sub(r'[^a-z0-9_]+', '_', d[whole].lower())).strip('_') or 'item'
    hits = []
    rest = whole
    for k in sorted((k for k in d if len(k) >= 2), key=len, reverse=True):
        if k and k in rest:
            hits.append((rest.index(k), d[k]))
            rest = rest.replace(k, ' ' * len(k))
    if hits:
        en = '_'.join(v for _, v in sorted(hits))
        return re.sub(r'_+', '_', re.sub(r'[^a-z0-9_]+', '_', en.lower())).strip('_') or 'item'

    parts = []
    for tok in re.split(r'[\s\-_]+', text):
        if not tok or tok.isdigit():
            continue
        en = en_of(tok, d)
        if en:
            parts.append(en)
    s2 = '_'.join(parts).lower()
    s2 = re.sub(r'[^a-z0-9_]+', '_', s2)
    s2 = re.sub(r'_+', '_', s2).strip('_')
    return s2 or 'item'


def extract_key(name, d):
    """从旧文件名里抽选择器 key：r01 / g02 / c03 / menu-view"""
    stem = os.path.splitext(name)[0]
    keys = []
    for pat, fmt in ((r'\br(\d{1,2})\b', 'r{:02d}'), (r'\bg(\d{1,2})\b', 'g{:02d}'),
                     (r'\bc(\d{1,2})\b', 'c{:02d}')):
        m = re.search(pat, stem)
        if m:
            keys.append(fmt.format(int(m.group(1))))
    # row-1 / row3 这类写法
    m = re.search(r'row[-_]?(\d{1,2})', stem)
    if m and not any(k.startswith('r') for k in keys):
        keys.append('r{:02d}'.format(int(m.group(1))))
    # 中文序号：第2条 / 第6个核 / 第 3 行
    m = re.search(r'第\s*(\d{1,2})', stem)
    if m and not any(k.startswith('r') for k in keys):
        keys.append('r{:02d}'.format(int(m.group(1))))
    m = re.search(r'\b(\d+x\d+)\b', stem)
    if m:
        keys.append(m.group(1))
    if 'menu' in stem and 'view' in stem:
        keys.append('menu-view')
    return '-'.join(keys)


def label_of(name, d):
    stem = os.path.splitext(name)[0]
    stem = re.sub(r'^\d{1,2}[-_]', '', stem)          # 去掉旧 NN
    stem = re.sub(r'(?i)\b(row[-_]?\d+|r\d{1,2}|g\d{1,2}|c\d{1,2}|menu[-_]view)\b', ' ', stem)
    stem = re.sub(r'第\s*\d{1,2}\s*(条|个核|个|行)?', ' ', stem)
    stem = re.sub(r'\b\d+x\d+\b', ' ', stem)          # 尺寸进 key，不进 label
    stem = re.sub(r'[-_]+', ' ', stem)
    return slugify(stem, d)


def cmd_slug(args):
    d = load_dict(args.ts)
    label = slugify(args.label or '', d)
    parts = [args.number, label] if args.number else [label]
    if args.key:
        key = slugify(args.key, d).replace('_', '-')
        parts.append(key)
    print('-'.join(p for p in parts if p))


def cmd_dir(args):
    d = load_dict(args.ts)
    root = args.dir
    rows = []
    for dirpath, _dirnames, filenames in os.walk(root):
        pngs = sorted(f for f in filenames if f.endswith('.png'))
        if not pngs:
            continue
        seen = {}
        seq = 0
        for name in pngs:
            path = os.path.join(dirpath, name)
            h = hashlib.md5(open(path, 'rb').read()).hexdigest()
            if h in seen:                      # 内容重复 → 删掉后来者
                rows.append((path, None, 'dup'))
                continue
            label = label_of(name, d)
            key = extract_key(name, d)
            new = '{:02d}-{}{}.png'.format(seq, label, ('-' + key) if key else '')
            # 同名不同内容 → -v2
            base, n = new, 2
            while os.path.join(dirpath, new) in seen.values():
                new = base[:-4] + '-v{}.png'.format(n)
                n += 1
            seen[h] = os.path.join(dirpath, new)
            seq += 1
            rows.append((path, os.path.join(dirpath, new), ''))

    if args.dry_run:
        for old, new, why in rows:
            rel_old = os.path.relpath(old, root)
            if why == 'dup':
                print('{:<52} -> (drop, duplicate)'.format(rel_old))
            else:
                print('{:<52} -> {}'.format(rel_old, os.path.relpath(new, root)))
        print('\n共 {} 个文件（dry-run，未改名）'.format(len(rows)))
        return

    # 两阶段重命名，避免覆盖
    for old, new, why in rows:
        if new is None:
            continue
        if old != new:
            tmp = old + '.tmp-normalize'
            os.rename(old, tmp)
    for old, new, why in rows:
        if new is None:
            continue
        tmp = old + '.tmp-normalize'
        if os.path.exists(tmp):
            os.rename(tmp, new)

    for old, new, why in rows:
        rel_old = os.path.relpath(old, root)
        if why == 'dup':
            if os.path.exists(old):
                os.remove(old)          # 内容与保留的那张完全相同，直接删
            print('{:<52} -> (deleted, duplicate)'.format(rel_old))
        else:
            print('{:<52} -> {}'.format(rel_old, os.path.relpath(new, root)))
    print('\n共 {} 个文件'.format(len(rows)))


def main():
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest='cmd', required=True)

    s = sub.add_parser('slug')
    s.add_argument('--label', default='')
    s.add_argument('--key', default='')
    s.add_argument('--number', default='')
    s.add_argument('--ts', action='append', default=[])
    s.set_defaults(func=cmd_slug)

    d = sub.add_parser('dir')
    d.add_argument('dir')
    d.add_argument('--ts', action='append', default=[])
    d.add_argument('--dry-run', action='store_true')
    d.set_defaults(func=cmd_dir)

    args = ap.parse_args()
    if args.cmd == 'dir' and args.dry_run:
        args.func(args)
    else:
        args.func(args)


if __name__ == '__main__':
    main()
