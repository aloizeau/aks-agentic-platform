#!/usr/bin/env python3
"""Turn CRD YAML files into the JSON schemas kubeconform validates against.

One file per served version, named {kind}-{group}-{version}.json in lowercase.
Needs PyYAML; reads local files only. See README.md.
"""

import argparse
import json
import pathlib
import sys

import yaml

# No effect on validation: dropped to keep the files small.
ANNOTATIONS = {"default", "description", "example", "externalDocs", "title"}


def convert(node, close=True):
    """Convert an OpenAPI v3 structural schema to JSON Schema.

    close: refuse the fields the schema does not declare. Off below allOf, anyOf,
    oneOf and not, whose branches only name the fields they constrain.
    """
    if not isinstance(node, dict):  # additionalProperties: true | false
        return node

    out = {}
    for key, value in node.items():
        if key in ANNOTATIONS or key == "nullable" or key.startswith("x-kubernetes-"):
            continue
        if key == "properties":
            out[key] = {name: convert(child, close) for name, child in value.items()}
        elif key in ("items", "additionalProperties"):
            out[key] = convert(value, close)
        elif key in ("allOf", "anyOf", "oneOf"):
            out[key] = [convert(child, close=False) for child in value]
        elif key == "not":
            out[key] = convert(value, close=False)
        else:
            out[key] = value

    if node.get("x-kubernetes-int-or-string"):
        out["type"] = ["integer", "string"]
    if node.get("nullable"):
        if "type" in out:
            types = out["type"] if isinstance(out["type"], list) else [out["type"]]
            out["type"] = [*types, "null"]
        if "enum" in out and None not in out["enum"]:
            out["enum"] = [*out["enum"], None]
    if (
        close
        and "properties" in out
        and "additionalProperties" not in out
        and not node.get("x-kubernetes-preserve-unknown-fields")
    ):
        out["additionalProperties"] = False
    return out


def schemas(crd):
    """Yield (Kind/version, file name, JSON schema) for each served version."""
    group, kind = crd["spec"]["group"], crd["spec"]["names"]["kind"]
    for version in crd["spec"]["versions"]:
        if not version["served"]:
            continue
        name = f"{kind}-{group}-{version['name']}.json".lower()
        schema = convert(version["schema"]["openAPIV3Schema"])
        # Every object has them, whether or not the CRD declares them.
        for field, kind_of in (("apiVersion", "string"), ("kind", "string"), ("metadata", "object")):
            schema.setdefault("properties", {}).setdefault(field, {"type": kind_of})
        schema = {"$schema": "http://json-schema.org/draft-07/schema#", **schema}
        yield f"{kind}/{version['name']}", name, schema


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("crds", nargs="+", type=pathlib.Path, metavar="CRD_YAML")
    parser.add_argument("--only", nargs="+", metavar="KIND/VERSION", help="default: every served version")
    parser.add_argument("--output", type=pathlib.Path, default=pathlib.Path(__file__).parent, metavar="DIR")
    args = parser.parse_args()

    missing = set(args.only or [])
    for path in args.crds:
        with path.open(encoding="utf-8") as stream:
            for document in yaml.safe_load_all(stream):
                if not document or document.get("kind") != "CustomResourceDefinition":
                    continue
                for key, name, schema in schemas(document):
                    if args.only and key not in args.only:
                        continue
                    missing.discard(key)
                    text = json.dumps(schema, sort_keys=True, separators=(",", ":"))
                    (args.output / name).write_text(text + "\n", encoding="utf-8", newline="\n")
                    print(name)
    if missing:
        sys.exit(f"Not found in the given files: {', '.join(sorted(missing))}")


if __name__ == "__main__":
    main()
