# =============================================================================
# Oasis32 Hermetic System Workspace Build Targets (`host/cmake/o32.cmake`)
# =============================================================================
# Builds all `o32/` targets directly into `o32/build/...`.
# =============================================================================

# --- BIOS (`o32/bios/private/main.mw` -> `o32/build/bios/bios.{bin,uf2}`) ---
oasis32_add_midway_bios(bios o32/bios/private/main.mw OUT_DIR "${O32_ROOT}/build/bios")

# --- Native Midway (`o32/midway/{mwa,mwc,mwtest}/main.mw`) ---
oasis32_add_midway_executable(mwa    o32/midway/mwa/main.mw)
oasis32_add_midway_executable(mwc    o32/midway/mwc/main.mw)
oasis32_add_midway_executable(mwtest o32/midway/mwtest/main.mw)

# --- DOS Tools (`o32/dos/tools/<tool>/main.mw`) ---
set(_DOS_TOOLS
    bin_to_uf2 cat cls cp df dl ed er font fontedit help ls mkdir mkdos mv
    pack rm rmdir serialstat serialterm touch ul unpack write_obt
)
set(_DOS_TOOL_TARGETS "")
set(_DOS_TOOL_OUTPUTS "")
foreach(_tool IN LISTS _DOS_TOOLS)
    oasis32_add_midway_executable(${_tool} "o32/dos/tools/${_tool}/main.mw")
    list(APPEND _DOS_TOOL_TARGETS "${_tool}-oex")
    list(APPEND _DOS_TOOL_OUTPUTS "${O32_ROOT}/build/dos/tools/${_tool}/${_tool}.oex")
endforeach()

# --- On-System Helpfiles Audit (`o32/helpfiles/*.txt`) ---
file(GLOB O32_HELPFILES CONFIGURE_DEPENDS "${O32_ROOT}/helpfiles/*.txt")
set(_helpfiles_audit_stamp "${CMAKE_BINARY_DIR}/helpfiles_audit.stamp")
add_custom_command(
    OUTPUT "${_helpfiles_audit_stamp}"
    COMMAND ${Python3_EXECUTABLE} "${HOST_ROOT}/cmake/audit_helpfiles.py"
        "${O32_ROOT}/helpfiles"
        --stamp "${_helpfiles_audit_stamp}"
    DEPENDS
        "${HOST_ROOT}/cmake/audit_helpfiles.py"
        ${O32_HELPFILES}
    COMMENT "Auditing o32/helpfiles/*.txt (ASCII, <= 80 cols, links, reachability)"
    VERBATIM
)
add_custom_target(dos_audit_helpfiles DEPENDS "${_helpfiles_audit_stamp}")

# --- DOS Kernel & Install Bundle (`o32/build/dos/dos.obt`) ---
oasis32_add_midway_boot(dos o32/dos/private/main.mw KERNEL_ONLY OUT_DIR "${O32_ROOT}/build/dos")

set(_mkdos_script   "${HOST_ROOT}/tools/oasis_cli/mkdos.py")
set(_dos_manifest   "${O32_ROOT}/dos/dos.manifest")
set(_dos_kernel_obt "${O32_ROOT}/build/dos/dos_kernel.obt")
set(_dos_bundle_obt "${O32_ROOT}/build/dos/dos.obt")
file(GLOB_RECURSE _O32_LIB_MW_FILES CONFIGURE_DEPENDS "${O32_ROOT}/lib/*.mw")

add_custom_command(
    OUTPUT "${_dos_bundle_obt}"
    COMMAND ${Python3_EXECUTABLE} "${_mkdos_script}" "${_dos_manifest}"
    DEPENDS
        dos_kernel_only-obt
        dos_audit_helpfiles
        mwa-oex
        mwc-oex
        ${_DOS_TOOL_TARGETS}
        "${_mkdos_script}"
        "${_dos_manifest}"
        "${_dos_kernel_obt}"
        "${O32_ROOT}/build/midway/mwa/mwa.oex"
        "${O32_ROOT}/build/midway/mwc/mwc.oex"
        ${_DOS_TOOL_OUTPUTS}
        "${O32_ROOT}/dos/private/banner.txt"
        "${O32_ROOT}/midway/errors.txt"
        "${O32_ROOT}/midway/helpfiles/midway-oasis32.txt"
        ${O32_HELPFILES}
        ${_O32_LIB_MW_FILES}
    COMMENT "Packing o32/build/dos/dos.obt via mkdos.py (o32/dos/dos.manifest)"
    VERBATIM
)
add_custom_target(dos-obt ALL DEPENDS "${_dos_bundle_obt}")

# --- System Test Suites (`o32/{bios,lib,dos}/unit_tests.mw`, `o32/hw_test/`) ---
oasis32_add_midway_executable(unit_tests o32/bios/unit_tests.mw TARGET bios_unit_tests-oex)
oasis32_add_midway_executable(unit_tests o32/lib/unit_tests.mw  TARGET lib_unit_tests-oex)
oasis32_add_midway_executable(unit_tests o32/dos/unit_tests.mw  TARGET dos_unit_tests-oex)
oasis32_add_midway_boot(hw_test          o32/hw_test/main.mw)

# --- Direct Workspace Archive (`build/o32.opack`, skipping only `build`) ---
file(GLOB_RECURSE _O32_SRC_FILES CONFIGURE_DEPENDS
    "${O32_ROOT}/ROOT"
    "${O32_ROOT}/test.cq"
    "${O32_ROOT}/bios/*"
    "${O32_ROOT}/dos/*"
    "${O32_ROOT}/helpfiles/*"
    "${O32_ROOT}/hw_test/*"
    "${O32_ROOT}/lib/*"
    "${O32_ROOT}/midway/*"
)
set(_o32_opack "${CMAKE_BINARY_DIR}/o32.opack")
add_custom_command(
    OUTPUT "${_o32_opack}"
    COMMAND ${Python3_EXECUTABLE} "${HOST_ROOT}/tools/oasis32_pack.py"
        -e build "${O32_ROOT}" "${_o32_opack}"
    DEPENDS
        "${HOST_ROOT}/tools/oasis32_pack.py"
        "${HOST_ROOT}/tools/pack_core.py"
        ${_O32_SRC_FILES}
    COMMENT "Packing o32/ workspace archive (build/o32.opack)"
    VERBATIM
)
add_custom_target(o32-opack ALL DEPENDS "${_o32_opack}")
