# 生成覆盖每个非测试源码文件的交互架构图、完整 SVG 和可检索 JSON 数据。
from __future__ import annotations

import argparse
import base64
import csv
import datetime as dt
import html
import importlib.util
import json
import math
import re
import subprocess
import sys
import tempfile
from collections import Counter, defaultdict
from pathlib import Path, PurePosixPath
from zipfile import ZipFile

HERE = Path(__file__).resolve().parent
_spec = importlib.util.spec_from_file_location('source_inventory', HERE / 'inventory.py')
inventory = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(inventory)


def group_for(path: str) -> str:
    parts = path.split('/')
    if path == 'plugins/bundled/catalog.json':
        return 'plugins/bundled/catalog'
    if parts[:2] == ['plugins', 'bundled']:
        return '/'.join(parts[:3])
    if parts[:3] == ['assets', 'plugins', 'bundled']:
        return 'assets/plugins/bundled · 安装工件'
    if path == 'lib/main.dart':
        return 'lib · 启动入口'
    if parts[:2] == ['lib', 'features']:
        feature = parts[2]
        if feature in {'stories', 'plugins', 'tavern_helper_plugin', 'chat_resources', 'model_settings'} and len(parts) > 4:
            layer = parts[3]
            if feature == 'stories' and len(parts) > 5:
                return '/'.join(parts[2:5])
            return '/'.join(parts[2:4])
        return 'features/' + feature
    if parts[0] == 'lib':
        return '/'.join(parts[:3]) if parts[1] == 'core' else '/'.join(parts[:2])
    if parts[0] == 'android':
        return 'Android · Kotlin/Java 平台实现' if path.endswith(('.kt', '.java')) else 'Android · 资源与构建'
    return parts[0] + ' · ' + {'assets': '随包 JavaScript', 'pigeons': '平台通道契约', 'tool': '源码与生成工具', 'scripts': '开发脚本'}.get(parts[0], '')


def wrapped(text: str, width: int) -> list[str]:
    lines, line, size = [], '', 0
    for character in text:
        unit = 2 if ord(character) > 255 else 1
        if size + unit > width:
            lines.append(line)
            line, size = '', 0
        line += character
        size += unit
    if line:
        lines.append(line)
    return lines or ['']


def layout(nodes: list[dict]) -> tuple[list[dict], int, int]:
    grouped = defaultdict(list)
    for node in nodes:
        node['group'] = group_for(node['path'])
        grouped[node['group']].append(node)
    def order(name):
        if name.startswith('lib ·'): return (0, name)
        if name.startswith('lib/app'): return (1, name)
        if name.startswith('stories/'): return (2, name)
        if name.startswith('plugins/'): return (3, name)
        if 'plugin' in name: return (4, name)
        if name.startswith('lib/core'): return (6, name)
        if name.startswith('Android'): return (8, name)
        if name.startswith('pigeons'): return (7, name)
        if name.startswith(('tool', 'scripts')): return (10, name)
        return (5, name)
    lanes = [200.0] * 5
    node_width, gap, padding, group_width = 420, 18, 24, 1344
    groups = []
    for name in sorted(grouped, key=order):
        members = sorted(grouped[name], key=lambda n: n['path'])
        for node in members:
            node['titleLines'] = wrapped(node['name'], 40)
            node['purposeLines'] = wrapped(node['purpose'], 48)
            # 文件职责完整显示，具名声明的完整列表在右侧面板与 JSON 中保留。
            top = [d['name'] for d in node['declarations'] if d['kind'].upper() in {'CLASS', 'MIXIN', 'ENUM', 'EXTENSION', 'EXTENSION_TYPE', 'FUNCTION', 'TYPE_ALIAS', 'RESOURCE'}]
            node['primarySymbols'] = ' · '.join(dict.fromkeys(top))
            node['symbolLines'] = wrapped(node['primarySymbols'], 51)[:2]
            node['w'] = node_width
            node['h'] = 48 + 21 * len(node['titleLines']) + 19 * len(node['purposeLines']) + 17 * len(node['symbolLines']) + 25
        rows = [members[i:i+3] for i in range(0, len(members), 3)]
        row_heights = [max(n['h'] for n in row) for row in rows]
        height = 94 + sum(row_heights) + gap * max(0, len(rows)-1) + padding
        lane = min(range(len(lanes)), key=lambda i: lanes[i])
        x, y = 64 + lane*(group_width+36), lanes[lane]
        group = {'name': name, 'x': x, 'y': y, 'w': group_width, 'h': height, 'count': len(members)}
        groups.append(group)
        ry = y + 94
        for row, row_height in zip(rows, row_heights):
            for j, node in enumerate(row):
                node['x'], node['y'] = x+padding+j*(node_width+gap), ry
            ry += row_height + gap
        lanes[lane] += height + 36
    return groups, int(128+5*group_width+4*36), int(max(lanes)+45)


def svg_document(data: dict, static: bool) -> str:
    esc = html.escape
    pieces = [f'<svg xmlns="http://www.w3.org/2000/svg" role="img" aria-label="Nyx 全部源码文件与关系图" viewBox="0 0 {data["width"]} {data["height"]}" width="{data["width"]}" height="{data["height"]}">',
        '<defs><marker id="arrow" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="6" markerHeight="6" orient="auto-start-reverse"><path d="M0 0 L10 5 L0 10 Z" fill="#45617e"/></marker></defs>',
        '<style>.file-node text{font-family:"Microsoft YaHei UI","Noto Sans SC",sans-serif;fill:#21364a}.file-node .body{fill:white;stroke:#a8b8c9;stroke-width:1.5}.file-node.generated .body{stroke-dasharray:8 5}.file-node.vendor .body{stroke-dasharray:2 4}.purpose{fill:#506176!important}.symbol{fill:#647385!important}.group-box{fill:#edf1f5;stroke:#b7c5d3;stroke-width:2}.group-label{font:700 27px "Microsoft YaHei UI",sans-serif;fill:#21364a}.group-subtitle{font:16px "Microsoft YaHei UI",sans-serif;fill:#54687b}.edge{fill:none;stroke:#45617e;stroke-width:1.5;opacity:.10}.edge.inherit{stroke-dasharray:8 5}.edge.channel{stroke-dasharray:3 5}</style>',
        f'<text x="64" y="82" style="font:700 48px Microsoft YaHei UI,sans-serif;fill:#203a56">Nyx 全源码文件级架构图</text>',
        f'<text x="64" y="130" style="font:24px Microsoft YaHei UI,sans-serif;fill:#52677e">{len(data["nodes"])} 个源码与插件工件文件 · {len(data["edges"])} 对文件关系 · {data["declarationCount"]} 个声明 · 不含测试</text>',
        '<text x="64" y="166" style="font:19px Microsoft YaHei UI,sans-serif;fill:#52677e">箭头从引用或调用方指向目标定义文件。交互页面可按类型筛选，并展开关系依据和源码行号。</text>']
    for group in data['groups']:
        pieces.append(f'<g><rect class="group-box" x="{group["x"]}" y="{group["y"]}" width="{group["w"]}" height="{group["h"]}" rx="14"/><text class="group-label" x="{group["x"]+24}" y="{group["y"]+39}">{esc(group["name"])}</text><text class="group-subtitle" x="{group["x"]+24}" y="{group["y"]+67}">{group["count"]} 个文件 · 节点按源码路径排列</text></g>')
    pieces.append('<g id="relations">')
    lookup = {n['id']: n for n in data['nodes']}
    if static:
        for edge in data['edges']:
            a, b = lookup[edge['source']], lookup[edge['target']]
            x1, y1, x2, y2 = a['x']+a['w'], a['y']+a['h']/2, b['x'], b['y']+b['h']/2
            if x2 < a['x']:
                x1, x2 = a['x'], b['x']+b['w']
            dx = max(60, abs(x2-x1)*.42)
            sign = 1 if x2 > x1 else -1
            d = f'M{x1} {y1} C{x1+sign*dx} {y1},{x2-sign*dx} {y2},{x2} {y2}'
            kind = 'channel' if 'channel' in edge['kinds'] else 'inherit' if 'inherit' in edge['kinds'] else ''
            pieces.append(f'<path class="edge {kind}" d="{d}" marker-end="url(#arrow)"><title>{esc(edge["source"]+" → "+edge["target"]+" / "+", ".join(edge["kinds"]))}</title></path>')
    pieces.append('</g><g id="files">')
    for n in data['nodes']:
        classes = 'file-node'+(' generated' if n['generated'] else '')+(' vendor' if n['vendor'] else '')
        x, y, w, h = n['x'], n['y'], n['w'], n['h']
        tooltip = esc(n['path'] + chr(10) + n['purpose'])
        pieces.append(f'<g class="{classes}" id="{n["key"]}" data-key="{n["key"]}" role="button" tabindex="0" aria-label="{esc(n["path"]+"："+n["purpose"],quote=True)}"><title>{tooltip}</title><rect class="body" x="{x}" y="{y}" width="{w}" height="{h}" rx="8"/>')
        metadata = f'TPG 工件 · {n["bytes"]:,} 字节' if n.get('isArtifact') else f'{n["language"]} · {n["lines"]} 行 · {len(n["declarations"])} 个声明'
        pieces.append(f'<text x="{x+14}" y="{y+22}" font-size="12">{esc(metadata)}</text>')
        ty = y+48
        for line in n['titleLines']:
            pieces.append(f'<text x="{x+14}" y="{ty}" font-size="17" font-weight="700">{esc(line)}</text>')
            ty += 21
        ty += 3
        for line in n['purposeLines']:
            pieces.append(f'<text class="purpose" x="{x+14}" y="{ty}" font-size="15">{esc(line)}</text>')
            ty += 19
        ty += 8
        for line in n['symbolLines']:
            pieces.append(f'<text class="symbol" x="{x+14}" y="{ty}" font-size="13">{esc(line)}</text>')
            ty += 17
        pieces.append('</g>')
    pieces.append('</g></svg>')
    return '\n'.join(pieces)


def render_html(data: dict, downloads: dict[str, bytes]) -> str:
    payload = json.dumps(data, ensure_ascii=False, separators=(',', ':')).replace('<', '\\u003c').replace('\u2028', '\\u2028').replace('\u2029', '\\u2029')
    download_payload = json.dumps({
        name: {
            'mime': {'architecture.svg': 'image/svg+xml', 'files.csv': 'text/csv', 'architecture.json': 'application/json'}[name],
            'base64': base64.b64encode(content).decode('ascii'),
        }
        for name, content in downloads.items()
    }, separators=(',', ':'))
    css = (HERE / 'viewer.css').read_text(encoding='utf-8')
    js = (HERE / 'viewer.js').read_text(encoding='utf-8').replace('</script', '<\\/script')
    return f'''<!doctype html>
<!-- 展示当前源码快照的全部文件、定义、静态依赖及经源码核对的调度链。 -->
<html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Nyx · 全源码文件级架构图</title><style>{css}</style></head><body>
<header><div class="top"><h1>Nyx · 全源码文件级架构图</h1><div class="meta">{len(data['nodes']):,} 个文件 · {len(data['edges']):,} 对关系 · {data['declarationCount']:,} 个声明</div></div><div class="toolbar"><label for="group-filter">目录 <select id="group-filter"><option value="">全部源码目录</option></select></label><label for="edge-mode">连线 <select id="edge-mode"><option value="focus">当前文件 / 主调度关系</option><option value="all">全部关系（含导入与类型）</option><option value="none">仅文件目录</option></select></label><button id="clear">清除选择</button><button id="table-toggle" aria-pressed="false">文件目录表</button><span class="spacer"></span><a class="download" href="architecture.svg" download="architecture.svg" data-download="architecture.svg">完整 SVG</a><a class="download" href="files.csv" download="files.csv" data-download="files.csv">文件清单</a><a class="download" href="architecture.json" download="architecture.json" data-download="architecture.json">关系数据</a></div></header>
<div class="workspace"><aside class="left" aria-label="文件检索"><label for="search">搜索文件 / 职责 / 声明</label><input id="search" type="search" placeholder="chat_view_model / 插件 / NyxApp" autocomplete="off"><div id="match-count" class="count"></div><div id="file-list" class="list"></div></aside><main><div id="canvas" class="canvas">{svg_document(data, False)}</div><div id="hint" class="hint">每个矩形代表一个源码或工件文件 · 点击查看定义和调用 · 滚轮缩放 / 拖动平移</div><div class="zoom"><button id="zoom-in" aria-label="放大">＋</button><button id="zoom-out" aria-label="缩小">－</button><output id="zoom-level" aria-label="缩放比例"></output><button id="fit">全图</button></div><section id="table-view" class="table-view" aria-label="全部源码文件表"><table><thead><tr><th>文件路径</th><th>文件职责</th><th>语言</th><th>声明数</th></tr></thead><tbody id="table-body"></tbody></table></section></main><aside id="details" class="right" aria-label="文件定义与调度详情"></aside></div>
<footer><span>{html.escape(data['snapshot'])}</span><span id="edge-count"></span></footer><script id="architecture-data" type="application/json">{payload}</script><script id="architecture-downloads" type="application/json">{download_payload}</script><script>{js}</script></body></html>'''


def main() -> None:
    parser = argparse.ArgumentParser(description='生成非测试源码的全文件架构图')
    parser.add_argument('--root', type=Path, default=HERE.parent.parent)
    parser.add_argument('--dart', default='dart')
    parser.add_argument('--dart-data', type=Path)
    args = parser.parse_args()
    root = args.root.resolve()
    paths = inventory.source_files(root)
    output = root / 'docs/source-architecture'
    output.mkdir(parents=True, exist_ok=True)
    if args.dart_data:
        dart = json.loads(args.dart_data.read_text(encoding='utf-8'))
    else:
        with tempfile.TemporaryDirectory(prefix='source-architecture-') as temp:
            manifest, raw = Path(temp)/'files.json', Path(temp)/'dart.json'
            manifest.write_text(json.dumps([p.relative_to(root).as_posix() for p in paths]), encoding='utf-8')
            subprocess.run([args.dart, 'run', str(HERE/'extract_dart.dart'), str(root), str(manifest), str(raw)], cwd=root, check=True)
            dart = json.loads(raw.read_text(encoding='utf-8'))
    nodes = [inventory.record(root, path) for path in paths]
    by_id = {n['id']: n for n in nodes}
    edges = {}
    missing_dart = []
    def add(source, target, kind, symbol='', line=None, count=1, evidence='source', anchor=None):
        if source == target or source not in by_id or target not in by_id:
            return
        edge = edges.setdefault((source, target), {'source': source, 'target': target, 'kinds': [], 'evidence': []})
        if kind not in edge['kinds']: edge['kinds'].append(kind)
        item = {'kind': kind, 'symbol': symbol, 'line': line, 'count': count, 'basis': evidence}
        if anchor:
            item['anchor'] = anchor
        if item not in edge['evidence']: edge['evidence'].append(item)
    for i, node in enumerate(nodes):
        node['key'] = f'f{i:04d}'
        if node['language'] != 'Dart': continue
        facts = dart.get(node['id'], {})
        node['analysis'] = facts.get('status', 'missing')
        if node['analysis'] != 'resolved': missing_dart.append(node['id'])
        node['declarations'] = facts.get('declarations', [])
        node['unresolvedInvocations'] = facts.get('unresolvedInvocations', 0)
        node['external'] = []
        for directive in facts.get('directives', []):
            uri = directive.get('uri')
            target = directive.get('libraryPath')
            if uri:
                if uri.startswith('package:nyx/'):
                    target = 'lib/' + uri[len('package:nyx/'):]
                elif uri.startswith(('package:', 'dart:')):
                    node['external'].append(uri)
                    continue
                else:
                    target = (root / node['directory'] / uri).resolve().relative_to(root).as_posix()
            if target: add(node['id'], target, directive['kind'], uri or target, directive['line'], evidence='Dart AST directive')
        for reference in facts.get('references', []):
            add(node['id'], reference['target'], reference['kind'], reference['symbol'], reference['lines'][0] if reference['lines'] else None, reference['count'], 'Dart analyzer resolved element')
    texts = {n['id']: (root / n['id']).read_text(encoding='utf-8-sig', errors='replace') for n in nodes if not n['vendor'] and not n.get('isArtifact')}
    kotlin = [n for n in nodes if n['language'] in {'Kotlin', 'Java'}]
    symbols = defaultdict(list)
    for node in kotlin:
        for decl in node['declarations']:
            if decl['kind'] == 'class': symbols[decl['name']].append(node['id'])
    for node in kotlin:
        text = texts[node['id']]
        # 只为唯一可定位的类型名建边，标注为符号引用而非运行调用。
        for name, targets in symbols.items():
            if len(set(targets)) != 1: continue
            target = targets[0]
            if target == node['id']: continue
            match = re.search(r'\b' + re.escape(name) + r'\b', text)
            if match: add(node['id'], target, 'reference', name, text.count('\n', 0, match.start())+1, evidence='Kotlin/Java unique type token')
    for source, text in texts.items():
        for match in re.finditer(r'''["']((?:lib|assets|plugins|pigeons|android|tool|scripts)/[^"'\n]+\.(?:dart|kt|js|xml|py|css|html|ps1|json|tpg))["']''', text):
            target = match.group(1)
            add(source, target, 'asset' if target.startswith('assets/') else 'literal', target, text.count('\n', 0, match.start())+1, evidence='literal source path')
        if source.endswith('.py'):
            for match in re.finditer(r"['\"]([\w_-]+\.(?:py|dart|js|css))['\"]", text):
                target = str(PurePosixPath(source).parent / match.group(1))
                add(source, target, 'literal', match.group(1), text.count('\n', 0, match.start())+1, evidence='local tool source path')
    manifests = {
        json.loads(text)['id']: path
        for path, text in texts.items()
        if path.startswith('plugins/bundled/') and path.endswith('/manifest.json')
    }
    for source, text in texts.items():
        if not source.startswith('plugins/bundled/'):
            continue
        if source.endswith(('.js', '.mjs')):
            for match in re.finditer(r'''(?:\bfrom\s*|\bimport\s*)["'](\.[^"']+)["']''', text):
                target = (root / PurePosixPath(source).parent / match.group(1)).resolve().relative_to(root).as_posix()
                if target not in by_id:
                    raise RuntimeError(f'插件模块未纳入文件图 {source} -> {target}')
                add(source, target, 'import', match.group(1), text.count('\n', 0, match.start()) + 1, evidence='JavaScript module import')
        elif source.endswith('/manifest.json'):
            manifest = json.loads(text)
            contributions = manifest.get('contributions', {})
            for field, entry in [('entry', manifest['entry']), ('applicationImportEntry', contributions.get('applicationImportEntry'))]:
                if entry:
                    target = str(PurePosixPath(source).parent / entry)
                    if target not in by_id:
                        raise RuntimeError(f'插件入口未纳入文件图 {source} -> {target}')
                    add(source, target, 'binding', f'{field} 声明执行入口 {entry}', text.count('\n', 0, text.index(f'"{field}"')) + 1, evidence='plugin manifest entry')
            for dependency in contributions.get('dependencies', {}):
                if dependency in manifests:
                    add(source, manifests[dependency], 'binding', f'依赖启用且版本匹配的 {dependency}', text.count('\n', 0, text.index(f'"{dependency}"')) + 1, evidence='plugin manifest entry')
    for node in nodes:
        if not node.get('isArtifact'):
            continue
        with ZipFile(root / node['path']) as archive:
            for member in archive.namelist():
                if member.endswith('/'):
                    continue
                target = f'plugins/bundled/{Path(node["path"]).stem}/{member}'
                if target not in by_id:
                    raise RuntimeError(f'TPG 成员未纳入文件图 {node["path"]} -> {target}')
                if archive.read(member) != (root / target).read_bytes():
                    raise RuntimeError(f'TPG 成员与当前源码不一致 {node["path"]} -> {target}')
                add(node['path'], target, 'asset', f'TPG 成员 {member}', evidence='TPG archive member')
    manual_path = HERE / 'verified_links.json'
    manual = json.loads(manual_path.read_text(encoding='utf-8')) if manual_path.exists() else {'edges': [], 'flows': []}
    for edge in manual['edges']:
        if edge['source'] not in by_id or edge['target'] not in by_id:
            raise RuntimeError(f'动态装配关系端点不存在 {edge["source"]} -> {edge["target"]}')
        number = edge.get('line')
        if edge.get('anchor'):
            text = texts[edge['source']]
            position = text.find(edge['anchor'])
            if position < 0:
                raise RuntimeError(f'动态装配源码依据已变化 {edge["source"]} / {edge["anchor"]}')
            number = text.count('\n', 0, position) + 1
        add(edge['source'], edge['target'], edge['kind'], edge['label'], number, evidence='verified binding source', anchor=edge.get('anchor'))
    flows = manual['flows']
    for flow in flows:
        absent = [path for path in flow['paths'] if path not in by_id]
        if absent: raise RuntimeError(f'主链路径不存在：{absent}')
    if missing_dart:
        raise RuntimeError(f'Dart 文件尚未完整解析：{missing_dart}')
    groups, width, height = layout(nodes)
    now = dt.datetime.now().astimezone().strftime('%Y-%m-%d %H:%M %z')
    head = subprocess.check_output(['git', 'rev-parse', '--short', 'HEAD'], cwd=root, text=True).strip()
    data = {'nodes': nodes, 'edges': list(edges.values()), 'groups': groups, 'flows': flows, 'width': width, 'height': height,
        'declarationCount': sum(len(n['declarations']) for n in nodes),
        'scope': 'lib/、android/ 生产及构建源码、assets/ 随包 JavaScript、plugins/bundled/ 插件源码与清单、assets/plugins/bundled/ TPG 工件、pigeons/、tool/、scripts/。包含生成源码与第三方脚本。关系包括 Dart AST、JS 模块导入、插件清单入口、TPG 成员及核对过的动态装配。',
        'snapshot': f'源码快照 {now} · HEAD {head} + 当前工作区'}
    (output/'architecture.json').write_text(json.dumps(data, ensure_ascii=False, separators=(',', ':')), encoding='utf-8')
    (output/'architecture.svg').write_text(svg_document(data, True), encoding='utf-8')
    with (output/'files.csv').open('w', encoding='utf-8-sig', newline='') as stream:
        writer = csv.writer(stream)
        writer.writerow(['path', 'purpose', 'language', 'lines', 'declarations', 'generated', 'vendor', 'bytes', 'isArtifact', 'hashMode', 'sha256'])
        for n in nodes:
            writer.writerow([n['path'], n['purpose'], n['language'], n['lines'], len(n['declarations']), n['generated'], n['vendor'], n['bytes'], n['isArtifact'], n['hashMode'], n['sha256']])
    downloads = {name: (output / name).read_bytes() for name in ['architecture.svg', 'files.csv', 'architecture.json']}
    (output/'index.html').write_text(render_html(data, downloads), encoding='utf-8')
    print(json.dumps({'files': len(nodes), 'fileRelations': len(edges), 'declarations': data['declarationCount'], 'groups': len(groups), 'width': width, 'height': height, 'languages': dict(Counter(n['language'] for n in nodes)), 'output': str(output)}, ensure_ascii=False))


if __name__ == '__main__':
    main()
