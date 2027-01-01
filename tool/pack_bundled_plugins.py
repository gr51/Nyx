# 从预装脚本源码生成可复现的 TPG 工件和同步目录。
from hashlib import sha256
from io import BytesIO
import json
from os import fsync
from pathlib import Path
from tempfile import NamedTemporaryFile
from zipfile import ZIP_STORED, ZipFile, ZipInfo


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "plugins" / "bundled"
ASSETS = ROOT / "assets" / "plugins" / "bundled"
CATALOG = ROOT / "lib" / "app" / "di" / "app_bundled_plugins.dart"


def package_bytes(source):
    buffer = BytesIO()
    with ZipFile(buffer, "w", compression=ZIP_STORED) as archive:
        for file in sorted(source.rglob("*")):
            if file.is_file():
                info = ZipInfo(file.relative_to(source).as_posix())
                info.create_system = 3
                info.external_attr = 0o100644 << 16
                archive.writestr(info, file.read_bytes())
    return buffer.getvalue()


def write_atomic(target, data):
    if target.is_file() and target.read_bytes() == data:
        return
    pending = None
    try:
        with NamedTemporaryFile(dir=target.parent, prefix=f".{target.name}.", delete=False) as stream:
            pending = Path(stream.name)
            stream.write(data)
            stream.flush()
            fsync(stream.fileno())
        pending.replace(target)
    finally:
        if pending is not None:
            pending.unlink(missing_ok=True)


def dart_raw(value):
    # 当前目录为可信自有源码，三引号不能进入生成的 Dart 原始字符串。
    if "'''" in value:
        raise ValueError("Unsupported Dart raw string delimiter in catalog")
    return "r'''" + value + "'''"


def main():
    ASSETS.mkdir(parents=True, exist_ok=True)
    source_catalog = SOURCE / "catalog.json"
    entries = json.loads(source_catalog.read_text(encoding="utf-8"))
    artifacts = []
    lines = [
        "// 保存预装 TPG 工件摘要和清单，由 tool/pack_bundled_plugins.py 生成。",
        "import 'dart:convert';",
        "",
        "import 'package:nyx/features/plugins/data/services/plugin_manifest_codec.dart';",
        "import 'package:nyx/features/plugins/domain/models/bundled_plugin_catalog.dart';",
        "",
        "final appBundledPlugins = BundledPluginCatalog(entries: [",
    ]
    for entry in entries:
        package_id = entry["id"]
        source = SOURCE / package_id
        manifest = json.loads((source / "manifest.json").read_text(encoding="utf-8"))
        if manifest["id"] != package_id:
            raise ValueError(f"Mismatched bundled plugin ID: {package_id}")
        artifact = ASSETS / f"{package_id}.tpg"
        data = package_bytes(source)
        digest = sha256(data).hexdigest()
        previous = entry.get("previousDigests", [])
        if artifact.is_file():
            old_digest = sha256(artifact.read_bytes()).hexdigest()
            if old_digest != digest:
                previous = [old_digest, *previous]
        # 最近替换的工件优先迁移状态，回退源码时也不能将当前摘要列为历史。
        previous = list(dict.fromkeys(value for value in previous if value != digest))
        if previous:
            entry["previousDigests"] = previous
        else:
            entry.pop("previousDigests", None)
        artifacts.append((artifact, data))
        manifest_json = json.dumps(manifest, indent=2, ensure_ascii=False)
        asset_path = artifact.relative_to(ROOT).as_posix()
        lines += [
            "  BundledPluginEntry(",
            "    manifest: PluginManifestCodec.decode(utf8.encode(",
            f"{dart_raw(manifest_json)},",
            "    )),",
            f"    digest: '{digest}',",
            f"    assetPath: '{asset_path}',",
            f"    summary: {dart_raw(entry['summary'])},",
            *([] if entry["defaultEnabled"] else ["    defaultEnabled: false,"]),
            *[
                f"    {field}: {{{', '.join(repr(value) for value in entry[field])}}},"
                for field in ("previousDigests", "legacyStateDigests")
                if entry.get(field)
            ],
            "  ),",
        ]
    lines += ["]);", ""]
    # 先持久化旧摘要，再替换工件；中途失败后重跑仍保留完整升级来源。
    catalog_data = (json.dumps(entries, indent=2, ensure_ascii=False) + "\n").encode("utf-8")
    write_atomic(source_catalog, catalog_data)
    for artifact, data in artifacts:
        write_atomic(artifact, data)
    write_atomic(CATALOG, "\n".join(lines).encode("utf-8"))


if __name__ == "__main__":
    main()
