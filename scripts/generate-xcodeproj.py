#!/usr/bin/env python3
"""Generate a clean RadioAtlas.xcodeproj referencing all Swift sources, resources, and tests."""

import hashlib
import os
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PROJ_DIR = ROOT / "RadioAtlas.xcodeproj"
PROJ_DIR.mkdir(exist_ok=True)


def oid(name: str) -> str:
    return hashlib.sha1(name.encode("utf-8")).hexdigest()[:24].upper()


def collect_files(rel_dir: str, suffix: str) -> list[str]:
    base = ROOT / rel_dir
    if not base.exists():
        return []
    return sorted(
        str(p.relative_to(ROOT)).replace("\\", "/")
        for p in base.rglob(f"*{suffix}")
        if p.is_file()
    )


core_swift = collect_files("Sources/RadioAtlasCore", ".swift")
app_swift = collect_files("Sources/RadioAtlasApp", ".swift")
test_swift = collect_files("Tests/RadioAtlasCoreTests", ".swift")
resources = [
    "Sources/RadioAtlasCore/Resources/countries.json",
    "Sources/RadioAtlasCore/Resources/country-search.json",
    "Sources/RadioAtlasCore/Resources/NOTICE.md",
    "Sources/RadioAtlasCore/Resources/LICENSE",
]

all_files = core_swift + app_swift + test_swift + resources

file_refs = []
build_files = []
core_sources_ids = []
app_sources_ids = []
test_sources_ids = []
resource_build_ids = []

for path in all_files:
    fref = oid(f"FREF:{path}")
    bfile = oid(f"BFILE:{path}")
    name = os.path.basename(path)
    ftype = "sourcecode.swift" if path.endswith(".swift") else (
        "text.json" if path.endswith(".json") else "text"
    )
    file_refs.append(
        f'\t\t{fref} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = {ftype}; name = "{name}"; path = "{path}"; sourceTree = SOURCE_ROOT; }};'
    )
    build_files.append(
        f'\t\t{bfile} /* {name} */ = {{isa = PBXBuildFile; fileRef = {fref} /* {name} */; }};'
    )
    if path in core_swift:
        core_sources_ids.append(f"\t\t\t\t{bfile} /* {name} */,")
    elif path in app_swift:
        app_sources_ids.append(f"\t\t\t\t{bfile} /* {name} */,")
    elif path in test_swift:
        test_sources_ids.append(f"\t\t\t\t{bfile} /* {name} */,")
    elif path in resources:
        resource_build_ids.append(f"\t\t\t\t{bfile} /* {name} */,")

# Product references
prod_core = oid("PROD:libRadioAtlasCore.a")
prod_app = oid("PROD:RadioAtlas.app")
prod_tests = oid("PROD:RadioAtlasCoreTests.xctest")
bfile_core_link = oid("BFILE:link_core_into_app")
bfile_core_test_link = oid("BFILE:link_core_into_tests")

file_refs.extend([
    f'\t\t{prod_core} /* libRadioAtlasCore.a */ = {{isa = PBXFileReference; explicitFileType = archive.ar; includeInIndex = 0; path = libRadioAtlasCore.a; sourceTree = BUILT_PRODUCTS_DIR; }};',
    f'\t\t{prod_app} /* RadioAtlas.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = RadioAtlas.app; sourceTree = BUILT_PRODUCTS_DIR; }};',
    f'\t\t{prod_tests} /* RadioAtlasCoreTests.xctest */ = {{isa = PBXFileReference; explicitFileType = wrapper.cfbundle; includeInIndex = 0; path = RadioAtlasCoreTests.xctest; sourceTree = BUILT_PRODUCTS_DIR; }};',
])

build_files.extend([
    f'\t\t{bfile_core_link} /* libRadioAtlasCore.a in Frameworks */ = {{isa = PBXBuildFile; fileRef = {prod_core} /* libRadioAtlasCore.a */; }};',
    f'\t\t{bfile_core_test_link} /* libRadioAtlasCore.a in Frameworks */ = {{isa = PBXBuildFile; fileRef = {prod_core} /* libRadioAtlasCore.a */; }};',
])

grp_root = oid("GRP:root")
grp_products = oid("GRP:products")
grp_core = oid("GRP:core")
grp_app = oid("GRP:app")
grp_res = oid("GRP:resources")
grp_tests = oid("GRP:tests")

tgt_core = oid("TGT:RadioAtlasCore")
tgt_app = oid("TGT:RadioAtlas")
tgt_tests = oid("TGT:RadioAtlasCoreTests")
proj_id = oid("PROJ:RadioAtlas")

dep_app_core = oid("DEP:app->core")
dep_tests_core = oid("DEP:tests->core")
proxy_core = oid("PROXY:core")

cfg_proj_debug = oid("CFG:proj:debug")
cfg_proj_release = oid("CFG:proj:release")
cfg_list_proj = oid("CFGLIST:proj")

cfg_core_debug = oid("CFG:core:debug")
cfg_core_release = oid("CFG:core:release")
cfg_list_core = oid("CFGLIST:core")

cfg_app_debug = oid("CFG:app:debug")
cfg_app_release = oid("CFG:app:release")
cfg_list_app = oid("CFGLIST:app")

cfg_tests_debug = oid("CFG:tests:debug")
cfg_tests_release = oid("CFG:tests:release")
cfg_list_tests = oid("CFGLIST:tests")

phase_core_src = oid("PHASE:core:src")
phase_app_src = oid("PHASE:app:src")
phase_app_res = oid("PHASE:app:res")
phase_app_fw = oid("PHASE:app:fw")
phase_tests_src = oid("PHASE:tests:src")
phase_tests_res = oid("PHASE:tests:res")
phase_tests_fw = oid("PHASE:tests:fw")


def ref_children(paths: list[str]) -> str:
    return "\n".join(f'\t\t\t\t{oid(f"FREF:{p}")} /* {os.path.basename(p)} */,' for p in paths)


pbxproj = f"""// !$*UTF8*$!
{{
	archiveVersion = 1;
	classes = {{
	}};
	objectVersion = 56;
	objects = {{

/* Begin PBXBuildFile section */
{chr(10).join(build_files)}
/* End PBXBuildFile section */

/* Begin PBXContainerItemProxy section */
		{proxy_core} /* PBXContainerItemProxy */ = {{
			isa = PBXContainerItemProxy;
			containerPortal = {proj_id} /* Project object */;
			proxyType = 1;
			remoteGlobalIDString = {tgt_core};
			remoteInfo = RadioAtlasCore;
		}};
/* End PBXContainerItemProxy section */

/* Begin PBXFileReference section */
{chr(10).join(file_refs)}
/* End PBXFileReference section */

/* Begin PBXFrameworksBuildPhase section */
		{phase_app_fw} /* Frameworks */ = {{
			isa = PBXFrameworksBuildPhase;
			buildActionMask = 2147483647;
			files = (
				{bfile_core_link} /* libRadioAtlasCore.a in Frameworks */,
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
		{phase_tests_fw} /* Frameworks */ = {{
			isa = PBXFrameworksBuildPhase;
			buildActionMask = 2147483647;
			files = (
				{bfile_core_test_link} /* libRadioAtlasCore.a in Frameworks */,
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXFrameworksBuildPhase section */

/* Begin PBXGroup section */
		{grp_root} = {{
			isa = PBXGroup;
			children = (
				{grp_core} /* RadioAtlasCore */,
				{grp_app} /* RadioAtlasApp */,
				{grp_res} /* Resources */,
				{grp_tests} /* RadioAtlasCoreTests */,
				{grp_products} /* Products */,
			);
			sourceTree = "<group>";
		}};
		{grp_core} /* RadioAtlasCore */ = {{
			isa = PBXGroup;
			children = (
{ref_children(core_swift)}
			);
			name = RadioAtlasCore;
			sourceTree = "<group>";
		}};
		{grp_app} /* RadioAtlasApp */ = {{
			isa = PBXGroup;
			children = (
{ref_children(app_swift)}
			);
			name = RadioAtlasApp;
			sourceTree = "<group>";
		}};
		{grp_res} /* Resources */ = {{
			isa = PBXGroup;
			children = (
{ref_children(resources)}
			);
			name = Resources;
			sourceTree = "<group>";
		}};
		{grp_tests} /* RadioAtlasCoreTests */ = {{
			isa = PBXGroup;
			children = (
{ref_children(test_swift)}
			);
			name = RadioAtlasCoreTests;
			sourceTree = "<group>";
		}};
		{grp_products} /* Products */ = {{
			isa = PBXGroup;
			children = (
				{prod_core} /* libRadioAtlasCore.a */,
				{prod_app} /* RadioAtlas.app */,
				{prod_tests} /* RadioAtlasCoreTests.xctest */,
			);
			name = Products;
			sourceTree = "<group>";
		}};
/* End PBXGroup section */

/* Begin PBXNativeTarget section */
		{tgt_core} /* RadioAtlasCore */ = {{
			isa = PBXNativeTarget;
			buildConfigurationList = {cfg_list_core};
			buildPhases = (
				{phase_core_src} /* Sources */,
			);
			buildRules = (
			);
			dependencies = (
			);
			name = RadioAtlasCore;
			productName = RadioAtlasCore;
			productReference = {prod_core} /* libRadioAtlasCore.a */;
			productType = "com.apple.product-type.library.static";
		}};
		{tgt_app} /* RadioAtlas */ = {{
			isa = PBXNativeTarget;
			buildConfigurationList = {cfg_list_app};
			buildPhases = (
				{phase_app_src} /* Sources */,
				{phase_app_fw} /* Frameworks */,
				{phase_app_res} /* Resources */,
			);
			buildRules = (
			);
			dependencies = (
				{dep_app_core} /* PBXTargetDependency */,
			);
			name = RadioAtlas;
			productName = RadioAtlas;
			productReference = {prod_app} /* RadioAtlas.app */;
			productType = "com.apple.product-type.application";
		}};
		{tgt_tests} /* RadioAtlasCoreTests */ = {{
			isa = PBXNativeTarget;
			buildConfigurationList = {cfg_list_tests};
			buildPhases = (
				{phase_tests_src} /* Sources */,
				{phase_tests_fw} /* Frameworks */,
				{phase_tests_res} /* Resources */,
			);
			buildRules = (
			);
			dependencies = (
				{dep_tests_core} /* PBXTargetDependency */,
			);
			name = RadioAtlasCoreTests;
			productName = RadioAtlasCoreTests;
			productReference = {prod_tests} /* RadioAtlasCoreTests.xctest */;
			productType = "com.apple.product-type.bundle.unit-test";
		}};
/* End PBXNativeTarget section */

/* Begin PBXProject section */
		{proj_id} /* Project object */ = {{
			isa = PBXProject;
			attributes = {{
				BuildIndependentTargetsInParallel = 1;
				LastSwiftUpdateCheck = 1600;
				LastUpgradeCheck = 1600;
			}};
			buildConfigurationList = {cfg_list_proj};
			compatibilityVersion = "Xcode 14.0";
			developmentRegion = en;
			hasScannedForEncodings = 0;
			knownRegions = (
				en,
			);
			mainGroup = {grp_root};
			productRefGroup = {grp_products} /* Products */;
			projectDirPath = "";
			projectRoot = "";
			targets = (
				{tgt_app} /* RadioAtlas */,
				{tgt_core} /* RadioAtlasCore */,
				{tgt_tests} /* RadioAtlasCoreTests */,
			);
		}};
/* End PBXProject section */

/* Begin PBXResourcesBuildPhase section */
		{phase_app_res} /* Resources */ = {{
			isa = PBXResourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
{chr(10).join(resource_build_ids)}
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
		{phase_tests_res} /* Resources */ = {{
			isa = PBXResourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
{chr(10).join(resource_build_ids)}
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXResourcesBuildPhase section */

/* Begin PBXSourcesBuildPhase section */
		{phase_core_src} /* Sources */ = {{
			isa = PBXSourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
{chr(10).join(core_sources_ids)}
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
		{phase_app_src} /* Sources */ = {{
			isa = PBXSourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
{chr(10).join(app_sources_ids)}
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
		{phase_tests_src} /* Sources */ = {{
			isa = PBXSourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
{chr(10).join(test_sources_ids)}
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXSourcesBuildPhase section */

/* Begin PBXTargetDependency section */
		{dep_app_core} /* PBXTargetDependency */ = {{
			isa = PBXTargetDependency;
			target = {tgt_core} /* RadioAtlasCore */;
			targetProxy = {proxy_core} /* PBXContainerItemProxy */;
		}};
		{dep_tests_core} /* PBXTargetDependency */ = {{
			isa = PBXTargetDependency;
			target = {tgt_core} /* RadioAtlasCore */;
			targetProxy = {proxy_core} /* PBXContainerItemProxy */;
		}};
/* End PBXTargetDependency section */

/* Begin XCBuildConfiguration section */
		{cfg_proj_debug} /* Debug */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				ARCHS = "$(ARCHS_STANDARD)";
				CLANG_ENABLE_MODULES = YES;
				CODE_SIGN_IDENTITY = "-";
				COMBINE_HIDPI_IMAGES = YES;
				MACOSX_DEPLOYMENT_TARGET = 14.0;
				SDKROOT = macosx;
				SWIFT_OPTIMIZATION_LEVEL = "-Onone";
				SWIFT_VERSION = 6.0;
			}};
			name = Debug;
		}};
		{cfg_proj_release} /* Release */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				ARCHS = "$(ARCHS_STANDARD)";
				CLANG_ENABLE_MODULES = YES;
				CODE_SIGN_IDENTITY = "-";
				COMBINE_HIDPI_IMAGES = YES;
				MACOSX_DEPLOYMENT_TARGET = 14.0;
				SDKROOT = macosx;
				SWIFT_OPTIMIZATION_LEVEL = "-O";
				SWIFT_VERSION = 6.0;
			}};
			name = Release;
		}};
		{cfg_core_debug} /* Debug */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				PRODUCT_NAME = RadioAtlasCore;
				SWIFT_PACKAGE_NAME = RadioAtlasCore;
			}};
			name = Debug;
		}};
		{cfg_core_release} /* Release */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				PRODUCT_NAME = RadioAtlasCore;
				SWIFT_PACKAGE_NAME = RadioAtlasCore;
			}};
			name = Release;
		}};
		{cfg_app_debug} /* Debug */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				GENERATE_INFOPLIST_FILE = YES;
				INFOPLIST_KEY_CFBundleDisplayName = "Radio Atlas";
				INFOPLIST_KEY_LSApplicationCategoryType = "public.app-category.music";
				INFOPLIST_KEY_NSAppTransportSecurity_NSAllowsArbitraryLoads = YES;
				LD_RUNPATH_SEARCH_PATHS = "$(inherited) @executable_path/../Frameworks";
				PRODUCT_BUNDLE_IDENTIFIER = org.radioatlas.macos;
				PRODUCT_NAME = RadioAtlas;
			}};
			name = Debug;
		}};
		{cfg_app_release} /* Release */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				GENERATE_INFOPLIST_FILE = YES;
				INFOPLIST_KEY_CFBundleDisplayName = "Radio Atlas";
				INFOPLIST_KEY_LSApplicationCategoryType = "public.app-category.music";
				INFOPLIST_KEY_NSAppTransportSecurity_NSAllowsArbitraryLoads = YES;
				LD_RUNPATH_SEARCH_PATHS = "$(inherited) @executable_path/../Frameworks";
				PRODUCT_BUNDLE_IDENTIFIER = org.radioatlas.macos;
				PRODUCT_NAME = RadioAtlas;
			}};
			name = Release;
		}};
		{cfg_tests_debug} /* Debug */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				GENERATE_INFOPLIST_FILE = YES;
				PRODUCT_BUNDLE_IDENTIFIER = org.radioatlas.macos.tests;
				PRODUCT_NAME = RadioAtlasCoreTests;
			}};
			name = Debug;
		}};
		{cfg_tests_release} /* Release */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				GENERATE_INFOPLIST_FILE = YES;
				PRODUCT_BUNDLE_IDENTIFIER = org.radioatlas.macos.tests;
				PRODUCT_NAME = RadioAtlasCoreTests;
			}};
			name = Release;
		}};
/* End XCBuildConfiguration section */

/* Begin XCConfigurationList section */
		{cfg_list_proj} = {{
			isa = XCConfigurationList;
			buildConfigurations = (
				{cfg_proj_debug} /* Debug */,
				{cfg_proj_release} /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		}};
		{cfg_list_core} = {{
			isa = XCConfigurationList;
			buildConfigurations = (
				{cfg_core_debug} /* Debug */,
				{cfg_core_release} /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		}};
		{cfg_list_app} = {{
			isa = XCConfigurationList;
			buildConfigurations = (
				{cfg_app_debug} /* Debug */,
				{cfg_app_release} /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		}};
		{cfg_list_tests} = {{
			isa = XCConfigurationList;
			buildConfigurations = (
				{cfg_tests_debug} /* Debug */,
				{cfg_tests_release} /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		}};
/* End XCConfigurationList section */
	}};
	rootObject = {proj_id} /* Project object */;
}}
"""

(PROJ_DIR / "project.pbxproj").write_text(pbxproj, encoding="utf-8")
print(f"Wrote {PROJ_DIR / 'project.pbxproj'}")
