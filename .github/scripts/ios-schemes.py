import json
import subprocess

package = json.loads(subprocess.run(["swift", "package", "dump-package"], check=True, capture_output=True, text=True).stdout)
targets = {target["name"]: target for target in package["targets"]}


def needs_host_tools(name, seen=()):
    for dependency in targets[name].get("dependencies", []):
        if "product" in dependency and dependency["product"][1] == "swift-subprocess":
            return True
        local = dependency.get("byName") or dependency.get("target")
        if local and local[0] in targets and local[0] not in seen and needs_host_tools(local[0], seen + (name,)):
            return True
    return False


for product in package["products"]:
    if "library" in product["type"] and not any(needs_host_tools(target) for target in product["targets"]):
        print(product["name"])
