# =============================================================================
# Oasis32 User Workspace Demo Build Targets (`host/cmake/ws.cmake`)
# =============================================================================
# Builds all `ws/` targets directly into `ws/build/...`.
# =============================================================================

# --- Demo Boot Images (`ws/boot_images/<demo>/main.mw`) ---
foreach(_demo IN ITEMS drawrand hello_world paint video_disable)
    oasis32_add_midway_boot(${_demo} "ws/boot_images/${_demo}/main.mw")
endforeach()

# --- Apps (`ws/apps/golfpaint/`) ---
oasis32_add_midway_executable(golfpaint ws/apps/golfpaint/main.mw)
oasis32_add_midway_executable(unit_tests
    ws/apps/golfpaint/unit_tests.mw
    TARGET golfpaint_unit_tests-oex
)

# --- Itty (`ws/itty/`) ---
foreach(_imod IN ITEMS time file dos video input misc draw rand)
    itty_add_midway_imod(${_imod} "ws/itty/bindings/itty_mod_${_imod}.mw")
endforeach()

oasis32_add_midway_executable(itty_vm_stub ws/itty/vm_stub/main.mw)
oasis32_add_midway_executable(ittyc        ws/itty/ittyc/main.mw)

itty_add_midway_imod(test_imod ws/itty/ittytest/test_imod.mw)
oasis32_add_midway_executable(itty_unit_comp ws/itty/ittytest/itty_unit_comp.mw)
oasis32_add_midway_executable(itty_unit_gc
    ws/itty/ittytest/itty_unit_gc.mw
    DEPENDS "${WS_ROOT}/build/itty/ittytest/test_imod.imod"
)
add_dependencies(itty_unit_gc-oex test_imod-imod)
oasis32_add_midway_executable(itty_unit_vm ws/itty/ittytest/itty_unit_vm.mw)
oasis32_add_midway_executable(ittytest ws/itty/ittytest/ittytest.mw)

# --- Direct Workspace Archive (`build/ws.opack`, skipping only `build`) ---
file(GLOB_RECURSE _WS_SRC_FILES CONFIGURE_DEPENDS
    "${WS_ROOT}/ROOT"
    "${WS_ROOT}/test.cq"
    "${WS_ROOT}/apps/*"
    "${WS_ROOT}/boot_images/*"
    "${WS_ROOT}/itty/*"
)
set(_ws_opack "${CMAKE_BINARY_DIR}/ws.opack")
add_custom_command(
    OUTPUT "${_ws_opack}"
    COMMAND ${Python3_EXECUTABLE} "${HOST_ROOT}/tools/oasis32_pack.py"
        -e build "${WS_ROOT}" "${_ws_opack}"
    DEPENDS
        "${HOST_ROOT}/tools/oasis32_pack.py"
        "${HOST_ROOT}/tools/pack_core.py"
        ${_WS_SRC_FILES}
    COMMENT "Packing ws/ workspace archive (build/ws.opack)"
    VERBATIM
)
add_custom_target(ws-opack ALL DEPENDS "${_ws_opack}")
