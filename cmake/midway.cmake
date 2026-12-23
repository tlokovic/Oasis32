# =============================================================================
# Oasis32 Midway Plus/Core (.mw) CMake Build & Serial Deploy Helpers
# =============================================================================
# Auto-discovers the sibling `../midway` repository (override via -DMIDWAY_DIR).
# When `midway/python/mw_plus.py` is present, provides:
#   - oasis32_add_midway_executable(<base_name> <entry.mw> [INCLUDE_DIRS ...] [DEPENDS ...])
#       -> targets `<base_name>-oasis32-exe` and `send_<base_name>-oasis32-exe`
#   - oasis32_add_midway_boot(<base_name> <entry.mw> [KERNEL_ONLY] [INCLUDE_DIRS ...] [DEPENDS ...])
#       -> targets `<base_name>-oasis32-boot` and `send_<base_name>-oasis32-boot`
#          (when `KERNEL_ONLY` is set, emits `<base_name>_kernel.oasis32-boot`
#          and omits `send_*` so `oasis32_add_install_bundle` can wrap it)
#   - oasis32_add_midway_bios(<target_name> <entry.mw> [INCLUDE_DIRS ...] [DEPENDS ...])
#       -> target `<target_name>` emitting `<target_name>.bin` and `<target_name>.uf2`
# When `midway` is absent, all helpers are graceful no-ops so gas/ld builds
# continue working unchanged.
# =============================================================================

include_guard(GLOBAL)

set(MIDWAY_DIR "${OASIS32_ROOT}/../midway" CACHE PATH
    "Path to the sibling midway repository")
get_filename_component(MIDWAY_DIR "${MIDWAY_DIR}" ABSOLUTE)

set(OASIS32_MIDWAY_OPT "size" CACHE STRING
    "Midway Plus optimization level (size or basic)")

set(_OASIS32_MW_PLUS "${MIDWAY_DIR}/python/mw_plus.py")
if (EXISTS "${_OASIS32_MW_PLUS}")
    set(OASIS32_HAS_MIDWAY TRUE)
    file(GLOB _OASIS32_MW_COMPILER_SRCS CONFIGURE_DEPENDS
        "${MIDWAY_DIR}/python/*.py"
        "${MIDWAY_DIR}/python/midway_core/*.py"
        "${MIDWAY_DIR}/python/midway_plus/*.py"
    )
    if (NOT Python3_EXECUTABLE)
        find_package(Python3 COMPONENTS Interpreter REQUIRED)
    endif()
else()
    set(OASIS32_HAS_MIDWAY FALSE)
endif()

set(_OASIS32_MW_ABI_FILES
    "${OASIS32_ROOT}/include/midway/bios.mw"
    "${OASIS32_ROOT}/include/midway/bios_syscalls.mw"
    "${OASIS32_ROOT}/include/midway/devices.mw"
    "${OASIS32_ROOT}/include/midway/dos.mw"
    "${OASIS32_ROOT}/include/midway/dos_syscalls.mw"
    "${OASIS32_ROOT}/include/midway/keycodes.mw"
    "${OASIS32_ROOT}/include/midway/oa32.mw"
    "${OASIS32_ROOT}/include/midway/oaex.mw"
)

function(_oasis32_add_midway_image BASE_NAME EXT ENTRY_MW)
    if (NOT OASIS32_HAS_MIDWAY)
        return()
    endif()

    cmake_parse_arguments(MW "KERNEL_ONLY" "" "INCLUDE_DIRS;DEPENDS" ${ARGN})

    get_filename_component(_entry_abs "${ENTRY_MW}" ABSOLUTE
        BASE_DIR "${CMAKE_CURRENT_SOURCE_DIR}")
    if (MW_KERNEL_ONLY)
        set(_img_name "${BASE_NAME}_kernel.${EXT}")
    else()
        set(_img_name "${BASE_NAME}.${EXT}")
    endif()
    set(_out_img "${CMAKE_CURRENT_BINARY_DIR}/${_img_name}")
    set(_out_dep "${_out_img}.d")
    set(_target_name "${BASE_NAME}-${EXT}")
    set(_send_script "${OASIS32_ROOT}/tools/oaxf_send.py")

    set(_inc_flags
        -I "${OASIS32_ROOT}/include/midway"
        -I "${OASIS32_ROOT}/lib"
    )
    foreach(_dir IN LISTS MW_INCLUDE_DIRS)
        get_filename_component(_dir_abs "${_dir}" ABSOLUTE
            BASE_DIR "${CMAKE_CURRENT_SOURCE_DIR}")
        list(APPEND _inc_flags -I "${_dir_abs}")
    endforeach()

    set(_extra_deps "")
    foreach(_d IN LISTS MW_DEPENDS)
        get_filename_component(_d_abs "${_d}" ABSOLUTE
            BASE_DIR "${CMAKE_CURRENT_SOURCE_DIR}")
        list(APPEND _extra_deps "${_d_abs}")
    endforeach()

    add_custom_command(
        OUTPUT "${_out_img}"
        COMMAND ${Python3_EXECUTABLE} "${_OASIS32_MW_PLUS}"
            ${_inc_flags}
            --opt "${OASIS32_MIDWAY_OPT}"
            --out-dir "${CMAKE_CURRENT_BINARY_DIR}"
            --depfile "${_out_dep}"
            --depfile-target "${_out_img}"
            "${_entry_abs}"
        DEPFILE "${_out_dep}"
        DEPENDS
            "${_entry_abs}"
            ${_OASIS32_MW_COMPILER_SRCS}
            ${_OASIS32_MW_ABI_FILES}
            ${_extra_deps}
        COMMENT "Assembling ${_img_name} with Midway Plus (--opt ${OASIS32_MIDWAY_OPT})"
        VERBATIM
    )

    add_custom_target(${_target_name} ALL
        DEPENDS "${_out_img}"
    )

    if (NOT MW_KERNEL_ONLY)
        add_custom_target(send_${_target_name}
            DEPENDS ${_target_name}
            COMMAND ${Python3_EXECUTABLE} "${_send_script}" "${_out_img}"
            COMMENT "Sending ${_img_name} to Oasis32 over serial"
            USES_TERMINAL
            VERBATIM
        )
    endif()
endfunction()

function(oasis32_add_midway_executable BASE_NAME ENTRY_MW)
    _oasis32_add_midway_image("${BASE_NAME}" "oasis32-exe" "${ENTRY_MW}" ${ARGN})
endfunction()

function(oasis32_add_midway_boot BASE_NAME ENTRY_MW)
    _oasis32_add_midway_image("${BASE_NAME}" "oasis32-boot" "${ENTRY_MW}" ${ARGN})
endfunction()

function(oasis32_add_midway_bios TARGET_NAME ENTRY_MW)
    if (NOT OASIS32_HAS_MIDWAY)
        return()
    endif()

    cmake_parse_arguments(MW "" "" "INCLUDE_DIRS;DEPENDS" ${ARGN})

    get_filename_component(_entry_abs "${ENTRY_MW}" ABSOLUTE
        BASE_DIR "${CMAKE_CURRENT_SOURCE_DIR}")
    set(_out_bin "${CMAKE_CURRENT_BINARY_DIR}/${TARGET_NAME}.bin")
    set(_out_uf2 "${CMAKE_CURRENT_BINARY_DIR}/${TARGET_NAME}.uf2")
    set(_out_dep "${_out_bin}.d")

    set(_inc_flags
        -I "${OASIS32_ROOT}/include/midway"
        -I "${OASIS32_ROOT}/internal/bios/include"
    )
    foreach(_dir IN LISTS MW_INCLUDE_DIRS)
        get_filename_component(_dir_abs "${_dir}" ABSOLUTE
            BASE_DIR "${CMAKE_CURRENT_SOURCE_DIR}")
        list(APPEND _inc_flags -I "${_dir_abs}")
    endforeach()

    set(_extra_deps "")
    foreach(_d IN LISTS MW_DEPENDS)
        get_filename_component(_d_abs "${_d}" ABSOLUTE
            BASE_DIR "${CMAKE_CURRENT_SOURCE_DIR}")
        list(APPEND _extra_deps "${_d_abs}")
    endforeach()

    add_custom_command(
        OUTPUT "${_out_bin}"
        COMMAND ${Python3_EXECUTABLE} "${_OASIS32_MW_PLUS}"
            ${_inc_flags}
            --opt "${OASIS32_MIDWAY_OPT}"
            --out-dir "${CMAKE_CURRENT_BINARY_DIR}"
            --depfile "${_out_dep}"
            --depfile-target "${_out_bin}"
            "${_entry_abs}"
        DEPFILE "${_out_dep}"
        DEPENDS
            "${_entry_abs}"
            ${_OASIS32_MW_COMPILER_SRCS}
            ${_extra_deps}
        COMMENT "Assembling ${TARGET_NAME}.bin with Midway Plus (--opt ${OASIS32_MIDWAY_OPT})"
        VERBATIM
    )

    _oasis32_resolve_picotool(_picotool)

    add_custom_command(
        OUTPUT "${_out_uf2}"
        COMMAND ${_picotool} uf2 convert --quiet
            "${_out_bin}" -t bin "${_out_uf2}" -o 0x10000000
            --family rp2350-riscv --platform rp2350 --abs-block
        DEPENDS "${_out_bin}"
        COMMENT "Converting ${TARGET_NAME}.bin to ${TARGET_NAME}.uf2"
        VERBATIM
    )

    add_custom_target(${TARGET_NAME} ALL
        DEPENDS "${_out_bin}" "${_out_uf2}"
    )
endfunction()
