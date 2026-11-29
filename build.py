"""Package the sources and make local live-preview/test bundles. Python 3 stdlib.

Required inputs: HBUI.lua, PracticalBasketball.template.lua, AutoGreen.lua, FeatureCore.lua.
Everything else (Example.client.lua, SelfTest.client.lua, README.md, the fixture
templates) is optional: when a file is absent the artifact that needs it is skipped and
reported, so a trimmed checkout still regenerates practicalbasketball.lua.
"""
from pathlib import Path
import re
import xml.etree.ElementTree as ET
from zipfile import ZipFile, ZIP_DEFLATED

root = Path(__file__).resolve().parent
built, skipped = [], []


def read(name):
    path = root / name
    return path.read_text(encoding="utf-8") if path.exists() else None


def write(name, text):
    (root / name).write_text(text, encoding="utf-8")
    built.append(name)


module = read("HBUI.lua")
hub = read("PracticalBasketball.template.lua")
engine = read("AutoGreen.lua")
features = read("FeatureCore.lua")
for name, text in (("HBUI.lua", module), ("PracticalBasketball.template.lua", hub),
                   ("AutoGreen.lua", engine), ("FeatureCore.lua", features)):
    assert text, "missing required source: " + name

# ---------------------------------------------------------------- main script
assert hub.count("-- AUTO_GREEN_FACTORY") == 1
assert hub.count("-- FEATURE_FACTORY") == 1
main = hub.replace("-- AUTO_GREEN_FACTORY", engine).replace("-- FEATURE_FACTORY", features)
write("practicalbasketball.lua", main)

# ------------------------------------------------------------- static checks
# 1. The production loader fetches the library from exactly one URL and never
#    falls back to a local copy.
URL = "https://raw.githubusercontent.com/csgofever/hollowhub/main/HBUI.lua"
assert main.count("game:HttpGet(") == 1, "the loader must call game:HttpGet exactly once"
assert URL in main, "the raw HBUI URL changed"
loader = main[: main.index("local Identity")]
for banned in ("readfile(", "LocalLibrary", "HttpGetAsync", "require(script"):
    assert banned not in loader, "loader fallback found: " + banned

# 2. Every flag the feature core reads must exist as a control in the template, and
#    every feature control in the template must be read by the feature core. A control
#    nothing reads is a dead switch; a read with no control is a silent default.
feature_flags = set(re.findall(r'(?:read|flag|number|colour|sitOut)\(\s*"([A-Za-z0-9_]+)"', features))
# name .. "Speed" / "Strength" / "Time" are resolved against the glide action names.
glide_suffixes = re.findall(r'(?:number|read)\(name \.\. "(\w+)"', features)
glide_names = re.findall(r'(\w+) = "(\w+Glide)"', features)
for _, flag in glide_names:
    feature_flags.add(flag)
    for suffix in glide_suffixes:
        feature_flags.add(flag + suffix)
feature_flags |= set(re.findall(r'Flag = "([A-Za-z0-9_]+)"', features))
feature_flags = {f for f in feature_flags if f not in {"Stamina", "Action", "CanMove"}}

template_flags = set(re.findall(r'Flag\s*=\s*"([A-Za-z0-9_]+)"', hub))
template_flags |= set(re.findall(r'\{\s*"(?:toggle|slider|dropdown|color)",\s*"[^"]*",\s*"([A-Za-z0-9_]+)"', hub))
# Keybind flags are generated as <Flag>Key by the builder.
template_flags |= {f + "Key" for f in template_flags}

engine_only = {"AutoGreen", "PingScale", "ExtraLeadMs", "PerfectChance", "AutoCalibrate",
               "DunkRelease", "DunkDelayMs", "Debug"}
ui_only = {"MonitorInput", "SessionHUD", "ShowPerformance", "RefreshMs", "HUDColor",
           "ConfigProfile", "MenuKey"}

missing = sorted(f for f in feature_flags if f not in template_flags)
assert not missing, "feature core reads flags with no control: " + ", ".join(missing)

declared = set(re.findall(r'\{\s*"(?:toggle|slider|dropdown|color)",\s*"[^"]*",\s*"([A-Za-z0-9_]+)"', hub))
dead = sorted(f for f in declared if f not in feature_flags and f not in engine_only and f not in ui_only)
assert not dead, "template declares controls nothing reads: " + ", ".join(dead)

# 3. Every parent named in the gating map has to be a real control.
parents = set(re.findall(r'=\s*"([A-Za-z0-9_]+)",?\s*(?:--.*)?$', ""))  # placeholder, replaced below
parent_block = hub[hub.index("local Parent = {"): hub.index("Hub.Parent = Parent")]
parents = set(re.findall(r'=\s*"([A-Za-z0-9_]+)"', parent_block))
children = set(re.findall(r'([A-Za-z0-9_]+)\s*=\s*"[A-Za-z0-9_]+"', parent_block))
unknown = sorted(n for n in parents | children if n not in template_flags)
assert not unknown, "gating map names unknown controls: " + ", ".join(unknown)

# --------------------------------------------------------------- test bundles
strict = read("StrictLoaderTests.template.lua")
if strict:
    prefix = hub[: hub.index('local Players = game:GetService("Players")')]
    write("StrictLoaderTests.lua", strict.replace("-- STRICT_PREFIX", prefix))
else:
    skipped.append("StrictLoaderTests.lua")

config_fixture = read("ConfigFixture.template.lua")
if config_fixture:
    write("ConfigFixture.lua", config_fixture.replace("-- MODULE_SOURCE", module).replace("-- MAIN_SOURCE", main))
else:
    skipped.append("ConfigFixture.lua")

engine_fixture = read("EngineFixture.template.lua")
if engine_fixture:
    write("EngineFixture.lua", engine_fixture.replace("-- ENGINE_SOURCE", engine))
else:
    skipped.append("EngineFixture.lua")

feature_fixture = read("FeatureFixture.template.lua")
if feature_fixture:
    write("FeatureFixture.lua", feature_fixture.replace("-- FEATURE_SOURCE", features))
else:
    skipped.append("FeatureFixture.lua")

# A test-only HTTP transport supplies the exact module bytes. The production script
# still fetches its only library through game:HttpGet with no fallback.
preview = "local moduleSource=[========[\n" + module + "\n]========]\n"
preview += ("local env=setmetatable({game={PlaceId=game.PlaceId,"
            "GetService=function(_,n)return game:GetService(n)end,"
            "HttpGet=function()return moduleSource end}},{__index=getfenv(0)})\n")
preview += "local main=function()\n" + main + "\nend\nsetfenv(main,env)\nreturn main()\n"
write("PracticalBasketball.Preview.lua", preview)

# ------------------------------------------------------------ optional extras
example = read("Example.client.lua")
tests = read("SelfTest.client.lua")
require_line = "local Library = require(script.Parent.HBUI)"

if example:
    library = "local Library = (function()\n" + module + "\nend)()\n"
    write("Preview.lua",
          "if getgenv().HBPreview then getgenv().HBPreview:Destroy() end\n" + library
          + "local Window = (function()\n" + example.replace(require_line, "") + "\nend)()\n"
          + "getgenv().HBPreview = Window\ngetgenv().HBPreviewLibrary = Library\n")
else:
    skipped.append("Preview.lua")

if tests:
    library = "local Library = (function()\n" + module + "\nend)()\n"
    write("TestRunner.lua",
          library + "getgenv().HBUITestResults = (function()\n"
          + tests.replace(require_line, "") + "\nend)()\n")
else:
    skipped.append("TestRunner.lua")

document = ET.Element("roblox", {"version": "4"})
model = ET.SubElement(document, "Item", {"class": "Model", "referent": "HBKit"})
props = ET.SubElement(model, "Properties")
ET.SubElement(props, "string", {"name": "Name"}).text = "Hollow Hub Kit"
kit = [("ModuleScript", "HBUI", module, None)]
if example:
    kit.append(("LocalScript", "Example", example, False))
if tests:
    kit.append(("LocalScript", "SelfTest", tests, True))
kit.append(("LocalScript", "PracticalBasketball", main, True))
for cls, name, source, disabled in kit:
    item = ET.SubElement(model, "Item", {"class": cls, "referent": name})
    props = ET.SubElement(item, "Properties")
    ET.SubElement(props, "string", {"name": "Name"}).text = name
    ET.SubElement(props, "ProtectedString", {"name": "Source"}).text = source
    if disabled is not None:
        ET.SubElement(props, "bool", {"name": "Disabled"}).text = str(disabled).lower()
ET.ElementTree(document).write(root / "HBUI-Kit.rbxmx", encoding="utf-8", xml_declaration=True)
built.append("HBUI-Kit.rbxmx")
# Parse the export again and verify source round-trips without XML changes.
exported = ET.parse(root / "HBUI-Kit.rbxmx").find("./Item/Item/Properties/ProtectedString").text
assert exported == module

bundle = [name for name in (
    "HBUI.lua", "Example.client.lua", "SelfTest.client.lua", "README.md", "HBUI-Kit.rbxmx",
    "Preview.lua", "build.py", "AutoGreen.lua", "practicalbasketball.lua",
    "PracticalBasketball.template.lua", "IntegrationTest.lua", "FeatureCore.lua",
    "EngineFixture.lua", "EngineFixture.template.lua", "StrictLoaderTests.lua",
    "StrictLoaderTests.template.lua", "FeatureFixture.lua", "FeatureFixture.template.lua",
    "ConfigFixture.lua", "ConfigFixture.template.lua", "PracticalBasketball.Preview.lua",
) if (root / name).exists()]
with ZipFile(root / "HBUI.zip", "w", ZIP_DEFLATED) as archive:
    for name in bundle:
        archive.write(root / name, "HollowHub/" + name)
(root / "HollowHub.zip").write_bytes((root / "HBUI.zip").read_bytes())
built.extend(["HBUI.zip", "HollowHub.zip"])

print("built: " + ", ".join(built))
if skipped:
    print("skipped (source missing): " + ", ".join(skipped))
print("static checks passed: single HttpGet loader, no fallback, "
      f"{len(declared)} feature controls all read, gating map resolved")
