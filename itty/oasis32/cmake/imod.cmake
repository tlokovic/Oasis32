# =============================================================================
# Itty PIC `.imod` Native Extension Module Build Helper (`imod.cmake`)
# =============================================================================
# Usage:
#   itty_add_imod(<name>
#       SOURCES <src1.S> [<src2.S> ...]
#       [LIBS <static_lib1> ...]
#   )
#
# Produces:
#   - Target `<name>-imod` (links `<name>_imod.elf` at base 0 with `-mno-relax
#     -Wl,--no-relax`, flattens to `${CMAKE_CURRENT_BINARY_DIR}/<name>.imod`,
#     and verifies zero .bss / zero relocations / valid "IMOD" header).
# =============================================================================

set(ITTY_IMOD_LD_TEMPLATE "${CMAKE_CURRENT_LIST_DIR}/imod.ld.S")
set(ITTY_IMOD_VERIFY_PY   "${CMAKE_CURRENT_LIST_DIR}/verify_imod.py")

function(itty_add_imod NAME)
    cmake_parse_arguments(IMOD "" "" "SOURCES;LIBS" ${ARGN})
    if (NOT IMOD_SOURCES)
        message(FATAL_ERROR "itty_add_imod(${NAME}): SOURCES is required")
    endif()

    set(_elf_target "${NAME}-imod")
    set(_ld_out     "${CMAKE_CURRENT_BINARY_DIR}/${NAME}_imod.ld")
    set(_imod_out   "${CMAKE_CURRENT_BINARY_DIR}/${NAME}.imod")
    set(_map_out    "${CMAKE_CURRENT_BINARY_DIR}/${NAME}_imod.map")
    set(_dis_out    "${CMAKE_CURRENT_BINARY_DIR}/${NAME}_imod.dis")

    add_custom_command(
        OUTPUT "${_ld_out}"
        COMMAND "${CMAKE_C_COMPILER}" -E -P -x c
            -I"${CMAKE_CURRENT_SOURCE_DIR}/core/include"
            -I"${OASIS32_ROOT}/bios/legacy_public"
            "${ITTY_IMOD_LD_TEMPLATE}"
            -o "${_ld_out}"
        DEPENDS "${ITTY_IMOD_LD_TEMPLATE}"
        COMMENT "Preprocessing ${_ld_out}"
        VERBATIM
    )

    add_executable("${_elf_target}"
        ${IMOD_SOURCES}
        "${_ld_out}"
    )

    set_target_properties("${_elf_target}" PROPERTIES
        OUTPUT_NAME "${NAME}_imod"
        SUFFIX ".elf"
        LINK_DEPENDS "${_ld_out}"
    )

    target_include_directories("${_elf_target}" PRIVATE
        "${CMAKE_CURRENT_SOURCE_DIR}/core/include"
    )

    target_compile_options("${_elf_target}" PRIVATE
        -march=rv32imac_zifencei
        -mabi=ilp32
        -mno-relax
        -g
    )

    target_link_libraries("${_elf_target}" PRIVATE
        oasis32_abi
        oasis32_dos_abi
        ${IMOD_LIBS}
    )

    target_link_options("${_elf_target}" PRIVATE
        -march=rv32imac_zifencei
        -mabi=ilp32
        -nostdlib
        -nostartfiles
        -nodefaultlibs
        -Wl,--build-id=none
        -Wl,--gc-sections
        -Wl,--no-relax
        "-Wl,-T,${_ld_out}"
        "-Wl,-Map,${_map_out}"
    )

    add_custom_command(
        TARGET "${_elf_target}" POST_BUILD
        COMMAND "${CMAKE_OBJCOPY}" -Obinary
            "$<TARGET_FILE:${_elf_target}>"
            "${_imod_out}"
        COMMAND "${Python3_EXECUTABLE}" "${ITTY_IMOD_VERIFY_PY}"
            "$<TARGET_FILE:${_elf_target}>"
            "${_imod_out}"
        BYPRODUCTS "${_imod_out}" "${_map_out}"
        COMMENT "Flattening and verifying ${NAME}.imod"
        VERBATIM
    )
endfunction()

# =============================================================================
# Midway PIC `.imod` Native Extension Module Build Helper
# =============================================================================
# Usage:
#   itty_add_midway_imod(<name> <entry.mw> [INCLUDE_DIRS ...] [DEPENDS ...])
#
# Produces:
#   - Target `<name>-imod` emitting `${CMAKE_CURRENT_BINARY_DIR}/<name>.imod`
#     and verifying the `"IMOD"` header & alignment via `verify_imod.py --raw`.
# =============================================================================
function(itty_add_midway_imod NAME ENTRY_MW)
    if (NOT OASIS32_HAS_MIDWAY)
        return()
    endif()

    cmake_parse_arguments(MW "" "" "INCLUDE_DIRS;DEPENDS" ${ARGN})

    get_filename_component(_entry_abs "${ENTRY_MW}" ABSOLUTE
        BASE_DIR "${CMAKE_CURRENT_SOURCE_DIR}")
    set(_imod_name   "${NAME}.imod")
    set(_out_imod    "${CMAKE_CURRENT_BINARY_DIR}/${_imod_name}")
    set(_out_dep     "${_out_imod}.d")
    set(_target_name "${NAME}-imod")

    set(_inc_flags
        -I "${OASIS32_ROOT}/bios/public"
        -I "${OASIS32_ROOT}/dos/public"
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
        OUTPUT "${_out_imod}"
        COMMAND ${Python3_EXECUTABLE} "${_OASIS32_MW_PLUS}"
            ${_inc_flags}
            --opt "${OASIS32_MIDWAY_OPT}"
            --out-dir "${CMAKE_CURRENT_BINARY_DIR}"
            --depfile "${_out_dep}"
            --depfile-target "${_out_imod}"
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
