# =============================================================================
# Oasis32 Midway Plus/Core (.mw) CMake Build Helpers
# =============================================================================
# Uses the in-repo `midway/` directory (`${OASIS32_ROOT}/midway`).
# When `midway/python/mwc.py` is present, provides:
#   - oasis32_add_midway_executable(<base_name> <entry.mw> [DEPENDS ...])
#       -> target `<base_name>-oex`
#   - oasis32_add_midway_boot(<base_name> <entry.mw> [KERNEL_ONLY] [DEPENDS ...])
#       -> target `<base_name>-obt` (or `<base_name>_kernel_only-obt`
#          when `KERNEL_ONLY` is set, emitting `<base_name>_kernel.obt`
#          for `tools/oasis_cli/mkdos.py` to bundle)
#   - oasis32_add_midway_bios(<target_name> <entry.mw> [DEPENDS ...])
#       -> target `<target_name>` emitting `<target_name>.bin` and `<target_name>.uf2`
# =============================================================================

include_guard(GLOBAL)

set(MIDWAY_DIR "${OASIS32_ROOT}/midway")
get_filename_component(MIDWAY_DIR "${MIDWAY_DIR}" ABSOLUTE)

set(OASIS32_MIDWAY_OPT "size" CACHE STRING
    "Midway Plus optimization level (size or basic)")

set(_OASIS32_MW_PLUS "${MIDWAY_DIR}/python/mwc.py")
if (NOT EXISTS "${_OASIS32_MW_PLUS}")
    message(FATAL_ERROR "Midway Plus compiler not found at ${_OASIS32_MW_PLUS}")
endif()
set(OASIS32_HAS_MIDWAY TRUE)
file(GLOB _OASIS32_MW_COMPILER_SRCS CONFIGURE_DEPENDS
    "${MIDWAY_DIR}/python/*.py"
    "${MIDWAY_DIR}/python/midway_core/*.py"
    "${MIDWAY_DIR}/python/midway_plus/*.py"
)
if (NOT Python3_EXECUTABLE)
    find_package(Python3 COMPONENTS Interpreter REQUIRED)
endif()

set(_OASIS32_MW_ABI_FILES
    "${OASIS32_ROOT}/lib/bios/bios.mw"
    "${OASIS32_ROOT}/lib/bios/devices.mw"
    "${OASIS32_ROOT}/lib/bios/keycodes.mw"
    "${OASIS32_ROOT}/lib/bios/oa32.mw"
    "${OASIS32_ROOT}/lib/dos/dos.mw"
    "${OASIS32_ROOT}/lib/dos/dos_util.mw"
    "${OASIS32_ROOT}/lib/dos/oaex.mw"
)

function(_oasis32_add_midway_image BASE_NAME EXT ENTRY_MW)
    if (NOT OASIS32_HAS_MIDWAY)
        return()
    endif()

    cmake_parse_arguments(MW "KERNEL_ONLY" "" "DEPENDS" ${ARGN})

    get_filename_component(_entry_abs "${ENTRY_MW}" ABSOLUTE
        BASE_DIR "${CMAKE_CURRENT_SOURCE_DIR}")
    if (MW_KERNEL_ONLY)
        set(_img_name "${BASE_NAME}_kernel.${EXT}")
        set(_target_name "${BASE_NAME}_kernel_only-${EXT}")
    else()
        set(_img_name "${BASE_NAME}.${EXT}")
        set(_target_name "${BASE_NAME}-${EXT}")
    endif()
    set(_out_img "${CMAKE_CURRENT_BINARY_DIR}/${_img_name}")
    set(_out_dep "${_out_img}.d")
    set(_out_map "${_out_img}.map")
    set(_out_size "${_out_img}.size.txt")

    set(_extra_deps "")
    foreach(_d IN LISTS MW_DEPENDS)
        get_filename_component(_d_abs "${_d}" ABSOLUTE
            BASE_DIR "${CMAKE_CURRENT_SOURCE_DIR}")
        list(APPEND _extra_deps "${_d_abs}")
    endforeach()

    add_custom_command(
        OUTPUT "${_out_img}"
        BYPRODUCTS "${_out_map}" "${_out_size}"
        COMMAND ${Python3_EXECUTABLE} "${_OASIS32_MW_PLUS}"
            --opt "${OASIS32_MIDWAY_OPT}"
            --out-dir "${CMAKE_CURRENT_BINARY_DIR}"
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
    if (NOT OASIS32_HAS_MIDWAY)
        return()
    endif()

    cmake_parse_arguments(MW "" "" "DEPENDS" ${ARGN})

    get_filename_component(_entry_abs "${ENTRY_MW}" ABSOLUTE
        BASE_DIR "${CMAKE_CURRENT_SOURCE_DIR}")
    set(_out_bin "${CMAKE_CURRENT_BINARY_DIR}/${TARGET_NAME}.bin")
    set(_out_uf2 "${CMAKE_CURRENT_BINARY_DIR}/${TARGET_NAME}.uf2")
    set(_out_dep "${_out_bin}.d")
    set(_out_map "${_out_bin}.map")
    set(_out_size "${_out_bin}.size.txt")

    set(_extra_deps "")
    foreach(_d IN LISTS MW_DEPENDS)
        get_filename_component(_d_abs "${_d}" ABSOLUTE
            BASE_DIR "${CMAKE_CURRENT_SOURCE_DIR}")
        list(APPEND _extra_deps "${_d_abs}")
    endforeach()

    add_custom_command(
        OUTPUT "${_out_bin}"
        BYPRODUCTS "${_out_map}" "${_out_size}"
        COMMAND ${Python3_EXECUTABLE} "${_OASIS32_MW_PLUS}"
            --opt "${OASIS32_MIDWAY_OPT}"
            --out-dir "${CMAKE_CURRENT_BINARY_DIR}"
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

    set(_bin_to_uf2 "${OASIS32_ROOT}/tools/oasis_cli/bin_to_uf2.py")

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
