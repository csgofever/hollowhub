"""Package the sources and make local live-preview/test bundles. Python 3 stdlib."""
from pathlib import Path
import xml.etree.ElementTree as ET
from zipfile import ZipFile, ZIP_DEFLATED

root = Path(__file__).resolve().parent
module = (root / "HBUI.lua").read_text(encoding="utf-8")
example = (root / "Example.client.lua").read_text(encoding="utf-8")
tests = (root / "SelfTest.client.lua").read_text(encoding="utf-8")
engine = (root / "AutoGreen.lua").read_text(encoding="utf-8")
fixture=(root / "EngineFixture.template.lua").read_text(encoding="utf-8")
(root / "EngineFixture.lua").write_text(fixture.replace("-- ENGINE_SOURCE",engine),encoding="utf-8")
hub = (root / "PracticalBasketball.template.lua").read_text(encoding="utf-8")
strict=(root / "StrictLoaderTests.template.lua").read_text(encoding="utf-8")
prefix=hub[:hub.index('local Players = game:GetService("Players")')]
(root / "StrictLoaderTests.lua").write_text(strict.replace("-- STRICT_PREFIX",prefix),encoding="utf-8")
assert hub.count("-- AUTO_GREEN_FACTORY") == 1
hub = hub.replace("-- AUTO_GREEN_FACTORY", engine)
features=(root / "FeatureCore.lua").read_text(encoding="utf-8")
feature_fixture=(root / "FeatureFixture.template.lua").read_text(encoding="utf-8")
(root / "FeatureFixture.lua").write_text(feature_fixture.replace("-- FEATURE_SOURCE",features),encoding="utf-8")
assert hub.count("-- FEATURE_FACTORY")==1
hub=hub.replace("-- FEATURE_FACTORY",features)
(root / "practicalbasketball.lua").write_text(hub, encoding="utf-8")
config_fixture=(root / "ConfigFixture.template.lua").read_text(encoding="utf-8")
config_fixture=config_fixture.replace("-- MODULE_SOURCE",module).replace("-- MAIN_SOURCE",hub)
(root / "ConfigFixture.lua").write_text(config_fixture,encoding="utf-8")
require_line = "local Library = require(script.Parent.HBUI)"
library = "local Library = (function()\n" + module + "\nend)()\n"
(root / "Preview.lua").write_text(
    "if getgenv().HBPreview then getgenv().HBPreview:Destroy() end\n" + library
    + "local Window = (function()\n" + example.replace(require_line, "") + "\nend)()\n"
    + "getgenv().HBPreview = Window\ngetgenv().HBPreviewLibrary = Library\n",
    encoding="utf-8",
)
(root / "TestRunner.lua").write_text(
    library + "getgenv().HBUITestResults = (function()\n"
    + tests.replace(require_line, "") + "\nend)()\n",
    encoding="utf-8",
)
# A test-only HTTP transport supplies the exact module bytes. The production
# script still fetches its only library through game:HttpGet with no fallback.
preview = "local moduleSource=[========[\n"+module+"\n]========]\n"
preview += "local env=setmetatable({game={PlaceId=game.PlaceId,GetService=function(_,n)return game:GetService(n)end,HttpGet=function()return moduleSource end}},{__index=getfenv(0)})\n"
preview += "local main=function()\n"+hub+"\nend\nsetfenv(main,env)\nreturn main()\n"
(root / "PracticalBasketball.Preview.lua").write_text(preview,encoding="utf-8")

document = ET.Element("roblox", {"version": "4"})
model = ET.SubElement(document, "Item", {"class": "Model", "referent": "HBKit"})
props = ET.SubElement(model, "Properties")
ET.SubElement(props, "string", {"name": "Name"}).text = "Hollow Hub Kit"
for cls, name, source, disabled in (
    ("ModuleScript", "HBUI", module, None),
    ("LocalScript", "Example", example, False),
    ("LocalScript", "SelfTest", tests, True),
    ("LocalScript", "PracticalBasketball", hub, True),
):
    item = ET.SubElement(model, "Item", {"class": cls, "referent": name})
    props = ET.SubElement(item, "Properties")
    ET.SubElement(props, "string", {"name": "Name"}).text = name
    ET.SubElement(props, "ProtectedString", {"name": "Source"}).text = source
    if disabled is not None:
        ET.SubElement(props, "bool", {"name": "Disabled"}).text = str(disabled).lower()
ET.ElementTree(document).write(root / "HBUI-Kit.rbxmx", encoding="utf-8", xml_declaration=True)
# Parse the export again and verify source round-trips without XML changes.
parsed = ET.parse(root / "HBUI-Kit.rbxmx")
exported = parsed.find("./Item/Item/Properties/ProtectedString").text
assert exported == module
with ZipFile(root / "HBUI.zip", "w", ZIP_DEFLATED) as archive:
    for name in ("HBUI.lua", "Example.client.lua", "SelfTest.client.lua", "README.md",
                 "HBUI-Kit.rbxmx", "Preview.lua", "build.py", "AutoGreen.lua",
                 "practicalbasketball.lua", "PracticalBasketball.template.lua", "IntegrationTest.lua", "FeatureCore.lua",
                 "EngineFixture.lua", "EngineFixture.template.lua", "StrictLoaderTests.lua", "StrictLoaderTests.template.lua",
                 "FeatureFixture.lua", "FeatureFixture.template.lua", "ConfigFixture.lua", "ConfigFixture.template.lua"):
        archive.write(root / name, "HollowHub/" + name)
(root / "HollowHub.zip").write_bytes((root / "HBUI.zip").read_bytes())
print("Built HollowHub.zip, compatibility HBUI.zip, and HBUI-Kit.rbxmx; XML round-trip verified.")
