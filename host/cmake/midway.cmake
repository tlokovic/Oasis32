# =============================================================================
# Oasis32 Midway Plus/Core (.mw) CMake Build Helpers (`host/cmake/midway.cmake`)
# =============================================================================
# Outputs are written directly into `<WS_ROOT>/build/<rel_dir>/` (mirroring
# Oasis32's `%` build tree 1-to-1 with zero `--out-dir` translation).
#
# Provides:
#   - oasis32_mw_out_dir(<entry_abs> <out_var>)
#   - oasis32_add_midway_executable(<base_name> <entry.mw> [TARGET <t>] [DEPENDS ...])
#   - oasis32_add_midway_boot(<base_name> <entry.mw> [KERNEL_ONLY] [DEPENDS ...])
#   - oasis32_add_midway_bios(<target_name> <entry.mw> [DEPENDS ...])
# =============================================================================

include_guard(GLOBAL)

set(OASIS32_MIDWAY_OPT "size" CACHE STRING
    "Midway Plus optimization level (size or basic)")

set(_OASIS32_MW_PLUS "${HOST_ROOT}/midway/python/mwc.py")
if (NOT EXISTS "${_OASIS32_MW_PLUS}")
    message(FATAL_ERROR "Midway Plus compiler not found at ${_OASIS32_MW_PLUS}")
endif()
set(OASIS32_HAS_MIDWAY TRUE)

file(GLOB _OASIS32_MW_COMPILER_SRCS CONFIGURE_DEPENDS
    "${HOST_ROOT}/midway/python/*.py"
    "${HOST_ROOT}/midway/python/midway_core/*.py"
    "${HOST_ROOT}/midway/python/midway_plus/*.py"
)
if (NOT Python3_EXECUTABLE)
    find_package(Python3 COMPONENTS Interpreter REQUIRED)
endif()

set(_OASIS32_MW_ABI_FILES
    "${O32_ROOT}/lib/bios/bios.mw"
    "${O32_ROOT}/lib/bios/devices.mw"
    "${O32_ROOT}/lib/bios/keycodes.mw"
    "${O32_ROOT}/lib/bios/oa32.mw"
    "${O32_ROOT}/lib/dos/dos.mw"
    "${O32_ROOT}/lib/dos/dos_util.mw"
    "${O32_ROOT}/lib/dos/oaex.mw"
)

# Compute `<WS_ROOT>/build/<rel_dir>` for an absolute `.mw` path under `o32/` or `ws/`.
function(oasis32_mw_out_dir ENTRY_ABS OUT_VAR)
    get_filename_component(_entry_dir "${ENTRY_ABS}" DIRECTORY)
    string(FIND "${_entry_dir}/" "${O32_ROOT}/" _o32_pos)
    string(FIND "${_entry_dir}/" "${WS_ROOT}/" _ws_pos)
    if (_o32_pos EQUAL 0)
        file(RELATIVE_PATH _rel "${O32_ROOT}" "${_entry_dir}")
        set(_out "${O32_ROOT}/build/${_rel}")
    elseif (_ws_pos EQUAL 0)
        file(RELATIVE_PATH _rel "${WS_ROOT}" "${_entry_dir}")
        set(_out "${WS_ROOT}/build/${_rel}")
    else()
        message(FATAL_ERROR "oasis32_mw_out_dir: ${ENTRY_ABS} is not under o32/ or ws/")
    endif()
    string(REGEX REPLACE "/+$" "" _out "${_out}")
    set(${OUT_VAR} "${_out}" PARENT_SCOPE)
endfunction()

function(_oasis32_add_midway_image BASE_NAME EXT ENTRY_MW)
    cmake_parse_arguments(MW "KERNEL_ONLY" "TARGET;OUT_DIR" "DEPENDS" ${ARGN})

    get_filename_component(_entry_abs "${ENTRY_MW}" ABSOLUTE
        BASE_DIR "${OASIS32_ROOT}")
    if (MW_OUT_DIR)
        set(_out_dir "${MW_OUT_DIR}")
    else()
        oasis32_mw_out_dir("${_entry_abs}" _out_dir)
    endif()

    if (MW_KERNEL_ONLY)
        set(_img_name "${BASE_NAME}_kernel.${EXT}")
        set(_target_name "${BASE_NAME}_kernel_only-${EXT}")
    else()
        set(_img_name "${BASE_NAME}.${EXT}")
        set(_target_name "${BASE_NAME}-${EXT}")
    endif()
    if (MW_TARGET)
        set(_target_name "${MW_TARGET}")
    endif()

    set(_out_img  "${_out_dir}/${_img_name}")
    set(_out_dep  "${_out_img}.d")
    set(_out_map  "${_out_img}.map")
    set(_out_size "${_out_img}.size.txt")

    set(_extra_deps "")
    foreach(_d IN LISTS MW_DEPENDS)
        get_filename_component(_d_abs "${_d}" ABSOLUTE
            BASE_DIR "${OASIS32_ROOT}")
        list(APPEND _extra_deps "${_d_abs}")
    endforeach()

    add_custom_command(
        OUTPUT "${_out_img}"
        BYPRODUCTS "${_out_map}" "${_out_size}"
        COMMAND ${Python3_EXECUTABLE} "${_OASIS32_MW_PLUS}"
            --opt "${OASIS32_MIDWAY_OPT}"
            --depfile "${_out_dep}"
            --depfile-target "${_out_img}"
            --map "${_out_map}"
            --size "${_out_size}"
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
endfunction()

function(oasis32_add_midway_executable BASE_NAME ENTRY_MW)
    _oasis32_add_midway_image("${BASE_NAME}" "oex" "${ENTRY_MW}" ${ARGN})
endfunction()

function(oasis32_add_midway_boot BASE_NAME ENTRY_MW)
    _oasis32_add_midway_image("${BASE_NAME}" "obt" "${ENTRY_MW}" ${ARGN})
endfunction()

function(oasis32_add_midway_bios TARGET_NAME ENTRY_MW)
    cmake_parse_arguments(MW "" "OUT_DIR" "DEPENDS" ${ARGN})

    get_filename_component(_entry_abs "${ENTRY_MW}" ABSOLUTE
        BASE_DIR "${OASIS32_ROOT}")
    if (MW_OUT_DIR)
        set(_out_dir "${MW_OUT_DIR}")
    else()
        oasis32_mw_out_dir("${_entry_abs}" _out_dir)
    endif()

    set(_out_bin  "${_out_dir}/${TARGET_NAME}.bin")
    set(_out_uf2  "${_out_dir}/${TARGET_NAME}.uf2")
    set(_out_dep  "${_out_bin}.d")
    set(_out_map  "${_out_bin}.map")
    set(_out_size "${_out_bin}.size.txt")

    set(_extra_deps "")
    foreach(_d IN LISTS MW_DEPENDS)
        get_filename_component(_d_abs "${_d}" ABSOLUTE
            BASE_DIR "${OASIS32_ROOT}")
        list(APPEND _extra_deps "${_d_abs}")
    endforeach()

    add_custom_command(
        OUTPUT "${_out_bin}"
        BYPRODUCTS "${_out_map}" "${_out_size}"
        COMMAND ${Python3_EXECUTABLE} "${_OASIS32_MW_PLUS}"
            --opt "${OASIS32_MIDWAY_OPT}"
            --depfile "${_out_dep}"
            --depfile-target "${_out_bin}"
            --map "${_out_map}"
            --size "${_out_size}"
            "${_entry_abs}"
        DEPFILE "${_out_dep}"
        DEPENDS
            "${_entry_abs}"
            ${_OASIS32_MW_COMPILER_SRCS}
            ${_extra_deps}
        COMMENT "Assembling ${TARGET_NAME}.bin with Midway Plus (--opt ${OASIS32_MIDWAY_OPT})"
        VERBATIM
    )

    set(_bin_to_uf2 "${HOST_ROOT}/tools/oasis_cli/bin_to_uf2.py")

    add_custom_command(
        OUTPUT "${_out_uf2}"
        COMMAND ${Python3_EXECUTABLE} "${_bin_to_uf2}"
            "${_out_bin}" "${_out_uf2}"
        DEPENDS "${_out_bin}" "${_bin_to_uf2}"
        COMMENT "Converting ${TARGET_NAME}.bin to ${TARGET_NAME}.uf2"
        VERBATIM
    )

    add_custom_target(${TARGET_NAME} ALL
        DEPENDS "${_out_bin}" "${_out_uf2}"
    )
endfunction()
