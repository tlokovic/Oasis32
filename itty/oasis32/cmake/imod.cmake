# =============================================================================
# Itty PIC `.imod` Native Extension Module Build Helper (`imod.cmake`)
# =============================================================================
# Usage:
#   itty_add_midway_imod(<name> <entry.mw> [OUT_DIR <dir>] [DEPENDS ...])
#
# Produces:
#   - Target `<name>-imod` emitting `<out_dir>/<name>.imod`
#     and verifying the `"IMOD"` header & alignment via `verify_imod.py --raw`.
# =============================================================================

set(ITTY_IMOD_VERIFY_PY "${CMAKE_CURRENT_LIST_DIR}/verify_imod.py")

function(itty_add_midway_imod NAME ENTRY_MW)
    cmake_parse_arguments(MW "" "OUT_DIR" "DEPENDS" ${ARGN})

    get_filename_component(_entry_abs "${ENTRY_MW}" ABSOLUTE
        BASE_DIR "${CMAKE_CURRENT_SOURCE_DIR}")
    set(_imod_name   "${NAME}.imod")
    if (MW_OUT_DIR)
        set(_out_dir "${MW_OUT_DIR}")
    else()
        set(_out_dir "${CMAKE_CURRENT_BINARY_DIR}")
    endif()
    set(_out_imod    "${_out_dir}/${_imod_name}")
    set(_out_dep     "${_out_imod}.d")
    set(_out_map     "${_out_imod}.map")
    set(_out_size    "${_out_imod}.size.txt")
    set(_target_name "${NAME}-imod")

    set(_extra_deps "")
    foreach(_d IN LISTS MW_DEPENDS)
        get_filename_component(_d_abs "${_d}" ABSOLUTE
            BASE_DIR "${CMAKE_CURRENT_SOURCE_DIR}")
        list(APPEND _extra_deps "${_d_abs}")
    endforeach()

    add_custom_command(
        OUTPUT "${_out_imod}"
        BYPRODUCTS "${_out_map}" "${_out_size}"
        COMMAND ${Python3_EXECUTABLE} "${_OASIS32_MW_PLUS}"
            --opt "${OASIS32_MIDWAY_OPT}"
            --out-dir "${_out_dir}"
            --depfile "${_out_dep}"
            --depfile-target "${_out_imod}"
            --map "${_out_map}"
            --size "${_out_size}"
            "${_entry_abs}"
        COMMAND ${Python3_EXECUTABLE} "${ITTY_IMOD_VERIFY_PY}"
            --raw "${_out_imod}"
        DEPFILE "${_out_dep}"
        DEPENDS
            "${_entry_abs}"
            "${ITTY_IMOD_VERIFY_PY}"
            ${_OASIS32_MW_COMPILER_SRCS}
            ${_OASIS32_MW_ABI_FILES}
            ${_extra_deps}
        COMMENT "Assembling and verifying ${_imod_name} with Midway Plus (--opt ${OASIS32_MIDWAY_OPT})"
        VERBATIM
    )

    add_custom_target(${_target_name} ALL
        DEPENDS "${_out_imod}"
    )
endfunction()
