# SPDX-License-Identifier: AGPL-3.0-only
"""Merges the SBOMs of an Android or iOS release into one CycloneDX 1.6 document.

Inputs: on Android the libraries of the APK (CycloneDX Gradle plugin, task
:app:cyclonedxDirectBom), the Rust crates of the engine library (cargo-cyclonedx for the bridge
and the platform's phone target), and the C libraries built into the engine library that no
package manager describes. The app is the document's main component. On Android the bridge hangs
below the Gradle module :engine, which packages it; on iOS, which has no other third-party code
(no Swift packages), directly below the app. The C libraries hang below the bridge. Run by
scripts/generate-sbom.sh.
"""

import argparse
import json
import uuid
from datetime import datetime, timezone

OWN_LICENCE = [{"license": {"id": "AGPL-3.0-only"}}]


def load(path):
    with open(path, encoding="utf-8") as file:
        return json.load(file)


def rename_refs(bom, renames):
    """Replaces bom-refs in components and dependencies, which refer to each other by them."""

    def walk(components):
        for component in components:
            component["bom-ref"] = renames.get(component["bom-ref"], component["bom-ref"])
            walk(component.get("components", []))

    walk(bom.get("components", []))
    if "component" in bom.get("metadata", {}):
        walk([bom["metadata"]["component"]])
    for dependency in bom.get("dependencies", []):
        dependency["ref"] = renames.get(dependency["ref"], dependency["ref"])
        dependency["dependsOn"] = [renames.get(ref, ref) for ref in dependency.get("dependsOn", [])]


def android_part(bom, version):
    """The Gradle SBOM without the licence texts (they belong in the notices) and with the
    app's own modules carrying the app's version and licence instead of 'unspecified'."""
    renames = {}
    for component in bom["components"]:
        for licence in component.get("licenses", []):
            licence.get("license", {}).pop("text", None)
        if "project_path=" in component["bom-ref"]:
            component["version"] = version
            component["licenses"] = OWN_LICENCE
            renames[component["bom-ref"]] = component["bom-ref"].replace("@unspecified", f"@{version}")
            component.pop("purl", None)
    rename_refs(bom, renames)
    return bom


def rust_part(bom, repo_root):
    """The cargo SBOM with the bridge (its main component) as an ordinary component. Its refs
    contain the absolute path of the checkout, which says nothing about the app; they are made
    relative to the repository."""
    text = json.dumps(bom).replace(f"path+file://{repo_root}/", "path+file:mumcord-mobile/")
    text = text.replace(f"file://{repo_root}/", "file:mumcord-mobile/")
    bom = json.loads(text)
    bridge = bom["metadata"]["component"]
    bridge["type"] = "library"
    bridge["licenses"] = OWN_LICENCE
    return bom, bridge


def keep_crates(bom, bridge, crates):
    """Drops the crates the phone library does not compile (crates: "name@version" lines of
    cargo tree), and every dependency edge to them."""
    with open(crates, encoding="utf-8") as file:
        wanted = set(file.read().split())
    kept = [c for c in bom["components"] if f"{c['name']}@{c['version']}" in wanted]
    found = {f"{c['name']}@{c['version']}" for c in kept} | {f"{bridge['name']}@{bridge['version']}"}
    if wanted - found:
        raise SystemExit(f"sbom-merge: cargo-cyclonedx lacks crates of the library: {sorted(wanted - found)[:5]}")
    refs = {c["bom-ref"] for c in kept} | {bridge["bom-ref"]}
    bom["components"] = kept
    bom["dependencies"] = [
        {"ref": d["ref"], "dependsOn": [ref for ref in d.get("dependsOn", []) if ref in refs]}
        for d in bom.get("dependencies", [])
        if d["ref"] in refs
    ]


def native_components(specs):
    components = []
    for spec in specs:
        name, version, licence, purl, description = spec.split("|")
        components.append(
            {
                "type": "library",
                "bom-ref": f"native:{name}@{version}",
                "name": name,
                "version": version,
                "description": description,
                "licenses": [{"license": {"id": licence}}],
                "purl": purl,
            }
        )
    return components


def ios_app(version):
    """The iOS app as the main component: no tool describes it, as the Gradle plugin does on
    Android."""
    return {
        "type": "application",
        "bom-ref": f"app:mumcord-mobile-ios@{version}",
        "group": "app.mumcord",
        "name": "mumcord-mobile",
        "version": version,
        "description": "Mumcord for iOS",
        "licenses": OWN_LICENCE,
        "externalReferences": [{"type": "vcs", "url": "https://github.com/Mumcord/mumcord-mobile"}],
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--platform", required=True, choices=["android", "ios"])
    parser.add_argument("--version", required=True)
    parser.add_argument("--android", help="SBOM of the Gradle plugin (Android only)")
    parser.add_argument("--rust", required=True, help="SBOM of cargo-cyclonedx for the bridge")
    parser.add_argument("--crates", required=True, help="name@version of each crate in the library (cargo tree)")
    parser.add_argument("--repo-root", required=True)
    parser.add_argument(
        "--native",
        action="append",
        default=[],
        help="name|version|SPDX licence|purl|description of a C library in the engine library",
    )
    parser.add_argument("--out", required=True)
    args = parser.parse_args()
    if (args.platform == "android") != (args.android is not None):
        parser.error("--android is required for the platform android and only allowed there")

    rust, bridge = rust_part(load(args.rust), args.repo_root)
    keep_crates(rust, bridge, args.crates)
    native = native_components(args.native)
    if args.platform == "android":
        android = android_part(load(args.android), args.version)
        app = android["metadata"]["component"]
        app["version"] = args.version
        app["licenses"] = OWN_LICENCE
        app["description"] = "Mumcord for Android"
        platform_components = android["components"]
        platform_dependencies = android["dependencies"]
        tools = ["cyclonedx-gradle-plugin", "cargo-cyclonedx"]
    else:
        app = ios_app(args.version)
        platform_components = []
        platform_dependencies = [{"ref": app["bom-ref"], "dependsOn": [bridge["bom-ref"]]}]
        tools = ["cargo-cyclonedx"]

    components = {}
    for component in platform_components + [bridge] + rust["components"] + native:
        components.setdefault(component["bom-ref"], component)

    dependencies = {}
    for dependency in platform_dependencies + rust["dependencies"]:
        entry = dependencies.setdefault(dependency["ref"], {"ref": dependency["ref"], "dependsOn": []})
        for ref in dependency.get("dependsOn", []):
            if ref not in entry["dependsOn"]:
                entry["dependsOn"].append(ref)
    if args.platform == "android":
        engine_module = next(ref for ref in dependencies if "project_path=%3Aengine" in ref)
        dependencies[engine_module]["dependsOn"].append(bridge["bom-ref"])
    bridge_entry = dependencies.setdefault(bridge["bom-ref"], {"ref": bridge["bom-ref"], "dependsOn": []})
    bridge_entry["dependsOn"].extend(component["bom-ref"] for component in native)
    for component in native:
        dependencies.setdefault(component["bom-ref"], {"ref": component["bom-ref"], "dependsOn": []})

    missing = {
        ref
        for entry in dependencies.values()
        for ref in [entry["ref"], *entry["dependsOn"]]
        if ref not in components and ref != app["bom-ref"]
    }
    if missing:
        raise SystemExit(f"sbom-merge: dependencies name unknown components: {sorted(missing)[:5]}")

    document = {
        "bomFormat": "CycloneDX",
        "specVersion": "1.6",
        "serialNumber": f"urn:uuid:{uuid.uuid4()}",
        "version": 1,
        "metadata": {
            "timestamp": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "tools": {"components": [{"type": "application", "name": tool} for tool in tools]},
            "component": app,
        },
        "components": list(components.values()),
        "dependencies": list(dependencies.values()),
    }
    with open(args.out, "w", encoding="utf-8") as file:
        json.dump(document, file, indent=2, ensure_ascii=False)
        file.write("\n")


if __name__ == "__main__":
    main()
