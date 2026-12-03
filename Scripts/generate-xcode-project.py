#!/usr/bin/env python3
"""Regenerate the checked-in macOS application project using only the Python standard library."""
from hashlib import sha1
from pathlib import Path
import json
import re

root = Path(__file__).resolve().parent.parent
project_dir = root / "SVGOptimiser.xcodeproj"
objects = {}


def ref(name):
    return sha1(name.encode()).hexdigest()[:24].upper()


def obj(key, isa, **values):
    identifier = ref(key)
    objects[identifier] = {"isa": isa, **values}
    return identifier


def quote(text):
    if re.fullmatch(r"[A-Za-z0-9_.]+", text):
        return text
    return json.dumps(text)


def render(value, indent=0):
    leading = "\t" * indent
    child = leading + "\t"
    if isinstance(value, dict):
        return "{\n" + "".join(
            f"{child}{quote(key)} = {render(entry, indent + 1)};\n" for key, entry in value.items()
        ) + leading + "}"
    if isinstance(value, list):
        return "(\n" + "".join(f"{child}{render(entry, indent + 1)},\n" for entry in value) + leading + ")"
    if isinstance(value, str):
        return quote(value)
    return str(value)


def file(path, kind, tree="<group>"):
    return obj("file:" + path, "PBXFileReference", path=path, lastKnownFileType=kind, sourceTree=tree)


def build_file(identifier):
    return obj("build:" + identifier, "PBXBuildFile", fileRef=identifier)


def phase(key, isa, files, **options):
    return obj(key, isa, files=files, buildActionMask=2147483647, runOnlyForDeploymentPostprocessing=0, **options)


def group(name, paths, path=None):
    settings = {"children": paths, "sourceTree": "<group>"}
    if path:
        settings["path"] = path
    else:
        settings["name"] = name
    return obj("group:" + name, "PBXGroup", **settings)


def configurations(key, base):
    configurations = []
    for name in ("Debug", "Release"):
        settings = dict(base)
        if key == "project":
            if name == "Debug":
                settings.update(ENABLE_TESTABILITY="YES", SWIFT_OPTIMIZATION_LEVEL="-Onone", DEBUG_INFORMATION_FORMAT="dwarf")
            else:
                settings.update(SWIFT_COMPILATION_MODE="wholemodule", DEBUG_INFORMATION_FORMAT="dwarf-with-dsym")
        configurations.append(obj(f"{key}:{name}", "XCBuildConfiguration", buildSettings=settings, name=name))
    return obj(key + ":config", "XCConfigurationList", buildConfigurations=configurations,
               defaultConfigurationIsVisible=0, defaultConfigurationName="Release")


def source_group(directory):
    files = [file(p.name, "sourcecode.swift") for p in sorted((root / directory).glob("*.swift"))]
    return group(directory, files, directory), [build_file(f) for f in files]


def package_product(target, package, name):
    dependency = obj(f"package:{target}:{name}", "XCSwiftPackageProductDependency", package=package, productName=name)
    return dependency, obj(f"link:{target}:{name}", "PBXBuildFile", productRef=dependency)


app_group, app_sources = source_group("Sources/SVGOptimiser")
tests_group, test_sources = source_group("Tests/OptimiserCoreTests")
info = file("Configuration/Info.plist", "text.plist.xml")
icon = file("Configuration/AppIcon.icns", "image.icns")
sparkle_license = file("Configuration/Sparkle-LICENSE.txt", "text")
app_product = file("SVG Optimiser.app", "wrapper.application", "BUILT_PRODUCTS_DIR")
test_product = file("OptimiserCoreTests.xctest", "wrapper.cfbundle", "BUILT_PRODUCTS_DIR")
products = group("Products", [app_product, test_product])
main_group = group("SVG Optimiser", [app_group, tests_group, info, icon, sparkle_license, products])
local = obj("local-package", "XCLocalSwiftPackageReference", relativePath=".")
remote = obj("sparkle-package", "XCRemoteSwiftPackageReference", repositoryURL="https://github.com/sparkle-project/Sparkle",
             requirement={"kind": "exactVersion", "version": "2.10.1"})
app_core, link_core = package_product("app", local, "OptimiserCore")
test_core, link_test_core = package_product("test", local, "OptimiserCore")
sparkle, link_sparkle = package_product("app", remote, "Sparkle")
copy_sparkle = obj("embed-sparkle", "PBXBuildFile", productRef=sparkle,
                  settings={"ATTRIBUTES": ["CodeSignOnCopy", "RemoveHeadersOnCopy"]})
app = obj("app", "PBXNativeTarget", name="SVG Optimiser", productName="SVG Optimiser",
          productReference=app_product, productType="com.apple.product-type.application",
          buildConfigurationList=configurations("app", {
              "PRODUCT_NAME": "SVG Optimiser",
              "EXECUTABLE_NAME": "SVGOptimiser",
              "PRODUCT_BUNDLE_IDENTIFIER": "local.svgoptimiser",
              "GENERATE_INFOPLIST_FILE": "NO",
              "INFOPLIST_FILE": "Configuration/Info.plist",
              "ENABLE_HARDENED_RUNTIME": "YES",
              "ENABLE_APP_SANDBOX": "NO",
              "CODE_SIGN_IDENTITY": "-",
              "CODE_SIGN_STYLE": "Manual",
              "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/../Frameworks"],
              "CURRENT_PROJECT_VERSION": 1,
              "MARKETING_VERSION": "0.1.0",
          }),
          buildPhases=[
              phase("app-sources", "PBXSourcesBuildPhase", app_sources),
              phase("app-link", "PBXFrameworksBuildPhase", [link_core, link_sparkle]),
              phase("app-resources", "PBXResourcesBuildPhase", [build_file(icon), build_file(sparkle_license)]),
              phase("app-embed", "PBXCopyFilesBuildPhase", [copy_sparkle], dstPath="", dstSubfolderSpec=10, name="Embed Frameworks"),
          ], buildRules=[], dependencies=[], packageProductDependencies=[app_core, sparkle])
test = obj("test", "PBXNativeTarget", name="OptimiserCoreTests", productName="OptimiserCoreTests",
           productReference=test_product, productType="com.apple.product-type.bundle.unit-test",
           buildConfigurationList=configurations("test", {
               "PRODUCT_NAME": "$(TARGET_NAME)", "PRODUCT_BUNDLE_IDENTIFIER": "local.svgoptimiser.tests",
               "GENERATE_INFOPLIST_FILE": "YES", "CODE_SIGN_IDENTITY": "-",
           }),
           buildPhases=[phase("test-sources", "PBXSourcesBuildPhase", test_sources),
                        phase("test-link", "PBXFrameworksBuildPhase", [link_test_core])],
           buildRules=[], dependencies=[], packageProductDependencies=[test_core])
project = obj("project", "PBXProject", mainGroup=main_group, productRefGroup=products, compatibilityVersion="Xcode 15.0",
              developmentRegion="en", knownRegions=["en", "Base"], projectDirPath="", projectRoot="",
              packageReferences=[local, remote], targets=[app, test],
              buildConfigurationList=configurations("project", {
                  "MACOSX_DEPLOYMENT_TARGET": "15.0", "SDKROOT": "macosx", "SWIFT_VERSION": "6.0",
                  "ARCHS": "$(ARCHS_STANDARD)", "ONLY_ACTIVE_ARCH": "NO", "CLANG_ENABLE_MODULES": "YES",
              }))
project_dir.mkdir(exist_ok=True)
(project_dir / "project.pbxproj").write_text(
    "// !$*UTF8*$!\n" + render({
        "archiveVersion": 1, "classes": {}, "objectVersion": 60,
        "objects": objects, "rootObject": project,
    }) + "\n"
)
schemes = project_dir / "xcshareddata/xcschemes"
schemes.mkdir(parents=True, exist_ok=True)


def build_ref(target, name, product):
    return f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target}" BuildableName="{product}" BlueprintName="{name}" ReferencedContainer="container:SVGOptimiser.xcodeproj"></BuildableReference>'


app_ref = build_ref(app, "SVG Optimiser", "SVG Optimiser.app")
test_ref = build_ref(test, "OptimiserCoreTests", "OptimiserCoreTests.xctest")
(schemes / "SVG Optimiser.xcscheme").write_text(f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="2600" version="1.7">
  <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES">
    <BuildActionEntries>
      <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{app_ref}</BuildActionEntry>
      <BuildActionEntry buildForTesting="YES" buildForRunning="NO" buildForProfiling="NO" buildForArchiving="NO" buildForAnalyzing="YES">{test_ref}</BuildActionEntry>
    </BuildActionEntries>
  </BuildAction>
  <TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB">
    <Testables><TestableReference skipped="NO">{test_ref}</TestableReference></Testables>
  </TestAction>
  <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB">
    <BuildableProductRunnable runnableDebuggingMode="0">{app_ref}</BuildableProductRunnable>
  </LaunchAction>
  <ProfileAction buildConfiguration="Release">
    <BuildableProductRunnable runnableDebuggingMode="0">{app_ref}</BuildableProductRunnable>
  </ProfileAction>
  <AnalyzeAction buildConfiguration="Debug"/>
  <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
""")
