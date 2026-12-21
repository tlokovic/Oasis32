# =============================================================================
# Oasis32 Shared CMake Helpers & Architectural Boundary Enforcement
# =============================================================================
# Provides:
#   1. `oasis32_abi` (INTERFACE target) exposing ONLY `include/` (public ABI).
#   2. `oasis32_preprocess_ld(...)` to preprocess `.ld.S` templates into `.ld`
#      scripts using `gcc -E -P -x c` with Ninja-compatible `DEPFILE` tracking.
#   3. `oasis32_add_bios_executable(...)` for the Flash-resident BIOS (XIP + UF2).
#   4. `oasis32_add_disk_executable(...)` for bootable disk images (strictly
#      isolated to `oasis32_abi` and `include/ld/boot_image.ld.S`).
#
# Reference: internal/docs/BootBehavior.md §5.3-§5.4
# =============================================================================

include_guard(GLOBAL)

# Anchor all Oasis32 SDK/ABI/script paths to this file's repository root so
# out-of-tree disk repositories can `include(.../Oasis32/cmake/oasis32.cmake)`.
get_filename_component(OASIS32_ROOT "${CMAKE_CURRENT_LIST_DIR}/.." ABSOLUTE)

# -----------------------------------------------------------------------------
# 1. Public ABI Header-Only Interface Target
# -----------------------------------------------------------------------------
if (NOT TARGET oasis32_abi)
    add_library(oasis32_abi INTERFACE)
    target_include_directories(oasis32_abi INTERFACE
        "${OASIS32_ROOT}/include"
    )
endif()

# -----------------------------------------------------------------------------
# Helper: Resolve RISC-V `nm` (fallback if existing build dir predates CMAKE_NM)
# -----------------------------------------------------------------------------
if (NOT CMAKE_NM AND CMAKE_OBJDUMP)
    get_filename_component(_oasis_objdump_dir "${CMAKE_OBJDUMP}" DIRECTORY)
    get_filename_component(_oasis_objdump_name "${CMAKE_OBJDUMP}" NAME_WE)
    string(REGEX REPLACE "-objdump$" "" _oasis_nm_triple "${_oasis_objdump_name}")
    find_program(CMAKE_NM
        NAMES "${_oasis_nm_triple}-nm"
        HINTS "${_oasis_objdump_dir}"
        REQUIRED
    )
endif()

# -----------------------------------------------------------------------------
# Helper: Resolve picotool executable (imported target or Pico extension PATH)
# -----------------------------------------------------------------------------
function(_oasis32_resolve_picotool OUT_VAR)
    if (TARGET picotool)
        set(${OUT_VAR} $<TARGET_FILE:picotool> PARENT_SCOPE)
    else()
        find_program(_picotool_bin
            NAMES picotool
            HINTS
                "${USERHOME}/.pico-sdk/picotool/${picotoolVersion}/picotool"
                "$ENV{USERPROFILE}/.pico-sdk/picotool/2.3.1/picotool"
                "$ENV{HOME}/.pico-sdk/picotool/2.3.1/picotool"
            REQUIRED
        )
        set(${OUT_VAR} "${_picotool_bin}" PARENT_SCOPE)
    endif()
endfunction()

# -----------------------------------------------------------------------------
# 2. Linker Script Preprocessor (.ld.S -> .ld with DEPFILE header tracking)
# -----------------------------------------------------------------------------
# Usage:
#   oasis32_preprocess_ld(
#       OUTPUT_VAR  <var receiving generated .ld path>
#       TEMPLATE    <path/to/script.ld.S>
#       OUTPUT_NAME <generated.ld>
#       INCLUDE_DIRS <dir1> [<dir2> ...]
#   )
function(oasis32_preprocess_ld)
    cmake_parse_arguments(LD "" "OUTPUT_VAR;TEMPLATE;OUTPUT_NAME" "INCLUDE_DIRS" ${ARGN})

    set(_out_ld "${CMAKE_CURRENT_BINARY_DIR}/${LD_OUTPUT_NAME}")
    set(_out_dep "${_out_ld}.d")

    set(_inc_flags "")
    foreach(_dir IN LISTS LD_INCLUDE_DIRS)
        list(APPEND _inc_flags "-I${_dir}")
    endforeach()

    add_custom_command(
        OUTPUT "${_out_ld}"
        COMMAND ${CMAKE_C_COMPILER} -E -P -x c
                ${_inc_flags}
                -MD -MF "${_out_dep}" -MT "${_out_ld}"
                "${LD_TEMPLATE}"
                -o "${_out_ld}"
        MAIN_DEPENDENCY "${LD_TEMPLATE}"
        DEPFILE "${_out_dep}"
        COMMENT "Preprocessing linker script ${LD_OUTPUT_NAME}"
        VERBATIM
    )

    set(${LD_OUTPUT_VAR} "${_out_ld}" PARENT_SCOPE)
endfunction()

# -----------------------------------------------------------------------------
# 3. BIOS Executable Helper (Flash-resident, private HW access)
# -----------------------------------------------------------------------------
# Usage:
#   oasis32_add_bios_executable(<target> [NO_RELAX] <src1.S> [<src2.S> ...])
function(oasis32_add_bios_executable TARGET_NAME)
    cmake_parse_arguments(BIOS "NO_RELAX" "" "" ${ARGN})
    set(_sources ${BIOS_UNPARSED_ARGUMENTS})

    oasis32_preprocess_ld(
        OUTPUT_VAR   _bios_ld
        TEMPLATE     "${OASIS32_ROOT}/internal/bios/ld/bios.ld.S"
        OUTPUT_NAME  "${TARGET_NAME}.ld"
        INCLUDE_DIRS "${OASIS32_ROOT}/include" "${OASIS32_ROOT}/internal/bios/include"
    )

    add_executable(${TARGET_NAME} ${_sources} "${_bios_ld}")

    # BIOS sees both the public ABI and its own PRIVATE internal hardware maps.
    target_link_libraries(${TARGET_NAME} PRIVATE oasis32_abi)
    target_include_directories(${TARGET_NAME} PRIVATE
        "${OASIS32_ROOT}/internal/bios/include"
    )

    set_target_properties(${TARGET_NAME} PROPERTIES
        LINKER_LANGUAGE ASM
        SUFFIX ".elf"
        LINK_DEPENDS "${_bios_ld}"
    )

    if (BIOS_NO_RELAX)
        target_compile_options(${TARGET_NAME} PRIVATE
            -march=rv32ima_zifencei_zicsr
            -mabi=ilp32
            -g
        )
    else()
        target_compile_options(${TARGET_NAME} PRIVATE
            -mcpu=hazard3-rp2350
            -g
        )
    endif()

    target_link_options(${TARGET_NAME} PRIVATE
        -nostdlib
        -nostartfiles
        -nodefaultlibs
        -Wl,--build-id=none
        -Wl,--gc-sections
        -Wl,-T,${_bios_ld}
        -Wl,-Map=$<TARGET_FILE:${TARGET_NAME}>.map
    )
    if (BIOS_NO_RELAX)
        target_link_options(${TARGET_NAME} PRIVATE -Wl,--no-relax)
    endif()

    _oasis32_resolve_picotool(_picotool)

    if (NOT Python3_EXECUTABLE)
        find_package(Python3 COMPONENTS Interpreter REQUIRED)
    endif()
    set(_size_report_script "${OASIS32_ROOT}/cmake/gen_size_report.py")

    add_custom_command(TARGET ${TARGET_NAME} POST_BUILD
        COMMAND ${CMAKE_OBJDUMP} -h $<TARGET_FILE:${TARGET_NAME}> > $<TARGET_FILE_DIR:${TARGET_NAME}>/${TARGET_NAME}.dis
        COMMAND ${CMAKE_OBJDUMP} -d $<TARGET_FILE:${TARGET_NAME}> >> $<TARGET_FILE_DIR:${TARGET_NAME}>/${TARGET_NAME}.dis
        COMMAND ${CMAKE_OBJCOPY} -Obinary $<TARGET_FILE:${TARGET_NAME}> $<TARGET_FILE_DIR:${TARGET_NAME}>/${TARGET_NAME}.bin
        COMMAND ${_picotool} uf2 convert --quiet $<TARGET_FILE:${TARGET_NAME}> $<TARGET_FILE_DIR:${TARGET_NAME}>/${TARGET_NAME}.uf2 --family rp2350-riscv --platform rp2350 --abs-block
        COMMAND ${Python3_EXECUTABLE} "${_size_report_script}"
            --elf $<TARGET_FILE:${TARGET_NAME}>
            --objdump "${CMAKE_OBJDUMP}"
            --nm "${CMAKE_NM}"
            --kind bios
            --name "${TARGET_NAME}"
            --out $<TARGET_FILE_DIR:${TARGET_NAME}>/${TARGET_NAME}.size.txt
        COMMENT "Generating ${TARGET_NAME}.dis, .bin, .uf2, and .size.txt"
        VERBATIM
    )
endfunction()

# -----------------------------------------------------------------------------
# 4. Bootable Disk Image Helper (Strictly Isolated to Public ABI)
# -----------------------------------------------------------------------------
# Usage:
#   oasis32_add_disk_executable(<base_name> [KERNEL_ONLY] [LINKER_SCRIPT <ld.S>]
#       [LD_INCLUDE_DIRS <dir> ...] [SOURCES] <src1.S> [<src2.S> ...])
#
# Creates CMake target `<base_name>-oasis32-boot` (and `send_<base_name>-oasis32-boot`
# unless KERNEL_ONLY), emitting `<base_name>.elf`, `.dis`, `.size.txt`, and
# `<base_name>.oasis32-boot` (or `<base_name>_kernel.oasis32-boot`).
function(oasis32_add_disk_executable BASE_NAME)
    set(TARGET_NAME "${BASE_NAME}-oasis32-boot")
    cmake_parse_arguments(
        DISK
        "KERNEL_ONLY"
        "LINKER_SCRIPT"
        "LD_INCLUDE_DIRS;SOURCES"
        ${ARGN}
    )
    set(_sources ${DISK_SOURCES} ${DISK_UNPARSED_ARGUMENTS})

    if (NOT DISK_LINKER_SCRIPT)
        set(DISK_LINKER_SCRIPT "${OASIS32_ROOT}/include/ld/boot_image.ld.S")
    endif()

    set(_ld_includes "${OASIS32_ROOT}/include")
    if (DISK_LD_INCLUDE_DIRS)
        list(APPEND _ld_includes ${DISK_LD_INCLUDE_DIRS})
    endif()

    oasis32_preprocess_ld(
        OUTPUT_VAR   _disk_ld
        TEMPLATE     "${DISK_LINKER_SCRIPT}"
        OUTPUT_NAME  "${BASE_NAME}.ld"
        INCLUDE_DIRS ${_ld_includes}
    )

    add_executable(${TARGET_NAME} ${_sources} "${_disk_ld}")

    # STRICT BOUNDARY: Disks link ONLY against oasis32_abi (never internal/bios/include).
    target_link_libraries(${TARGET_NAME} PRIVATE oasis32_abi)

    set_target_properties(${TARGET_NAME} PROPERTIES
        OUTPUT_NAME "${BASE_NAME}"
        LINKER_LANGUAGE ASM
        SUFFIX ".elf"
        LINK_DEPENDS "${_disk_ld}"
    )

    # Declared Oasis32 unprivileged RISC-V ISA (no CSR or vendor Xh3* extensions).
    target_compile_options(${TARGET_NAME} PRIVATE
        -march=rv32imac_zifencei
        -mabi=ilp32
        -g
    )

    target_link_options(${TARGET_NAME} PRIVATE
        -nostdlib
        -nostartfiles
        -nodefaultlibs
        -Wl,--build-id=none
        -Wl,--gc-sections
        -Wl,-T,${_disk_ld}
        -Wl,-Map=$<TARGET_FILE:${TARGET_NAME}>.map
    )

    if (NOT Python3_EXECUTABLE)
        find_package(Python3 COMPONENTS Interpreter REQUIRED)
    endif()

    set(_patch_crc_script "${OASIS32_ROOT}/cmake/patch_image_crc.py")
    set(_size_report_script "${OASIS32_ROOT}/cmake/gen_size_report.py")
    set(_send_script "${OASIS32_ROOT}/tools/oaxf_send.py")

    if (NOT DISK_KERNEL_ONLY)
        set(_img_name "${BASE_NAME}.oasis32-boot")
    else()
        set(_img_name "${BASE_NAME}_kernel.oasis32-boot")
    endif()

    add_custom_command(TARGET ${TARGET_NAME} POST_BUILD
        COMMAND ${CMAKE_OBJDUMP} -h $<TARGET_FILE:${TARGET_NAME}> > $<TARGET_FILE_DIR:${TARGET_NAME}>/${BASE_NAME}.dis
        COMMAND ${CMAKE_OBJDUMP} -d $<TARGET_FILE:${TARGET_NAME}> >> $<TARGET_FILE_DIR:${TARGET_NAME}>/${BASE_NAME}.dis
        COMMAND ${CMAKE_OBJCOPY} -Obinary $<TARGET_FILE:${TARGET_NAME}> $<TARGET_FILE_DIR:${TARGET_NAME}>/${_img_name}
        COMMAND ${Python3_EXECUTABLE} "${_patch_crc_script}" $<TARGET_FILE_DIR:${TARGET_NAME}>/${_img_name}
        COMMAND ${Python3_EXECUTABLE} "${_size_report_script}"
            --elf $<TARGET_FILE:${TARGET_NAME}>
            --objdump "${CMAKE_OBJDUMP}"
            --nm "${CMAKE_NM}"
            --kind ram
            --name "${BASE_NAME}"
            --out $<TARGET_FILE_DIR:${TARGET_NAME}>/${BASE_NAME}.size.txt
        COMMENT "Generating ${BASE_NAME}.dis, .size.txt, and CRC-stamped ${_img_name} boot image"
        VERBATIM
    )

    if (NOT DISK_KERNEL_ONLY)
        add_custom_target(send_${TARGET_NAME}
            DEPENDS ${TARGET_NAME}
            COMMAND ${Python3_EXECUTABLE} "${_send_script}" $<TARGET_FILE_DIR:${TARGET_NAME}>/${_img_name}
            COMMENT "Sending ${_img_name} to Oasis32 over serial"
            USES_TERMINAL
            VERBATIM
        )
    endif()
endfunction()

# ----------------------------------------------------------------------------
# oasis32_add_install_bundle(
#     TARGET <target>
#     [SUPER_LBA <128>]
#     [MAX_END_LBA <65536>]
#     [LABEL <DOS_INSTALL>]
#     [DIRS <abs_dir> ...]
#     [FILES "<abs_dest>|<host_src>" ...]
#     [TEXT_FILES "<abs_dest>|<host_src>" ...]
#     [GLOB_FILES "<abs_dest_dir>|<host_glob>" ...]
#     [GLOB_TEXT_FILES "<abs_dest_dir>|<host_glob>" ...]
#     [DEPENDS <extra_target_or_file> ...]
# )
#
# Declaratively packages a `KERNEL_ONLY` boot image together with a
# read-only OasisFS install volume into `<target>.oasis32-boot` and creates
# `<target>_bundle` (ALL) + `send_<target>-oasis32-boot`.
#
# `TEXT_FILES` and `GLOB_TEXT_FILES` normalize CRLF -> LF on pack; `FILES` and
# `GLOB_FILES` pack raw bytes verbatim. Glob variants use `CONFIGURE_DEPENDS`
# so adding, removing, or editing matched files triggers an incremental rebuild.
# ----------------------------------------------------------------------------
function(oasis32_add_install_bundle)
    cmake_parse_arguments(
        BUNDLE
        ""
        "TARGET;SUPER_LBA;MAX_END_LBA;LABEL"
        "DIRS;FILES;TEXT_FILES;GLOB_FILES;GLOB_TEXT_FILES;DEPENDS"
        ${ARGN}
    )

    if (NOT BUNDLE_TARGET)
        message(FATAL_ERROR "oasis32_add_install_bundle: TARGET is required")
    endif()
    if (NOT BUNDLE_SUPER_LBA)
        set(BUNDLE_SUPER_LBA 128)
    endif()
    if (NOT BUNDLE_MAX_END_LBA)
        set(BUNDLE_MAX_END_LBA 65536)
    endif()
    if (NOT BUNDLE_LABEL)
        set(BUNDLE_LABEL "DOS_INSTALL")
    endif()

    if (NOT Python3_EXECUTABLE)
        find_package(Python3 COMPONENTS Interpreter REQUIRED)
    endif()

    set(_pack_script "${OASIS32_ROOT}/cmake/pack_boot_bundle.py")
    set(_send_script "${OASIS32_ROOT}/tools/oaxf_send.py")
    set(_manifest_path "${CMAKE_CURRENT_BINARY_DIR}/${BUNDLE_TARGET}_install_manifest.txt")
    set(_kernel_img "${CMAKE_CURRENT_BINARY_DIR}/${BUNDLE_TARGET}_kernel.oasis32-boot")
    set(_output_img "${CMAKE_CURRENT_BINARY_DIR}/${BUNDLE_TARGET}.oasis32-boot")

    set(_manifest_content "# Auto-generated Oasis32 install volume manifest\n")
    foreach(_d IN LISTS BUNDLE_DIRS)
        string(APPEND _manifest_content "DIR ${_d}\n")
    endforeach()

    set(_file_deps "")
    foreach(_kind IN ITEMS FILE TEXTFILE)
        if (_kind STREQUAL "FILE")
            set(_entries ${BUNDLE_FILES})
        else()
            set(_entries ${BUNDLE_TEXT_FILES})
        endif()
        foreach(_f IN LISTS _entries)
            string(APPEND _manifest_content "${_kind} ${_f}\n")
            string(FIND "${_f}" "|" _sep_pos)
            if (NOT _sep_pos EQUAL -1)
                math(EXPR _src_start "${_sep_pos} + 1")
                string(SUBSTRING "${_f}" ${_src_start} -1 _src_path)
                # Only add plain paths (non-genex) directly to file DEPENDS;
                # built-target genex outputs are tracked via BUNDLE_DEPENDS.
                string(FIND "${_src_path}" "$<" _genex_pos)
                if (_genex_pos EQUAL -1)
                    list(APPEND _file_deps "${_src_path}")
                endif()
            endif()
        endforeach()
    endforeach()

    foreach(_kind IN ITEMS FILE TEXTFILE)
        if (_kind STREQUAL "FILE")
            set(_globs ${BUNDLE_GLOB_FILES})
        else()
            set(_globs ${BUNDLE_GLOB_TEXT_FILES})
        endif()
        foreach(_g IN LISTS _globs)
            string(FIND "${_g}" "|" _sep_pos)
            if (_sep_pos EQUAL -1)
                message(FATAL_ERROR "oasis32_add_install_bundle: expected '<abs_dest_dir>|<host_glob>', got '${_g}'")
            endif()
            string(SUBSTRING "${_g}" 0 ${_sep_pos} _dest_dir)
            math(EXPR _glob_start "${_sep_pos} + 1")
            string(SUBSTRING "${_g}" ${_glob_start} -1 _src_glob)
            string(REGEX REPLACE "/+$" "" _dest_dir "${_dest_dir}")

            file(GLOB _matched CONFIGURE_DEPENDS "${_src_glob}")
            if (NOT _matched)
                message(FATAL_ERROR "oasis32_add_install_bundle: glob '${_src_glob}' matched no files")
            endif()
            list(SORT _matched)

            foreach(_src_file IN LISTS _matched)
                get_filename_component(_fname "${_src_file}" NAME)
                string(APPEND _manifest_content "${_kind} ${_dest_dir}/${_fname}|${_src_file}\n")
                list(APPEND _file_deps "${_src_file}")
            endforeach()
        endforeach()
    endforeach()

    file(GENERATE OUTPUT "${_manifest_path}" CONTENT "${_manifest_content}")

    add_custom_command(
        OUTPUT "${_output_img}"
        COMMAND ${Python3_EXECUTABLE} "${_pack_script}"
            --kernel "${_kernel_img}"
            --manifest "${_manifest_path}"
            --output "${_output_img}"
            --super-lba ${BUNDLE_SUPER_LBA}
            --max-end-lba ${BUNDLE_MAX_END_LBA}
            --label "${BUNDLE_LABEL}"
        DEPENDS
            ${BUNDLE_TARGET}-oasis32-boot
            "${_pack_script}"
            "${_manifest_path}"
            ${_file_deps}
            ${BUNDLE_DEPENDS}
        COMMENT "Packing ${BUNDLE_TARGET}.oasis32-boot (resident kernel + read-only OAFS install volume)"
        VERBATIM
    )

    add_custom_target(${BUNDLE_TARGET}_bundle ALL
        DEPENDS "${_output_img}"
    )

    add_custom_target(send_${BUNDLE_TARGET}-oasis32-boot
        DEPENDS ${BUNDLE_TARGET}_bundle
        COMMAND ${Python3_EXECUTABLE} "${_send_script}" "${_output_img}"
        COMMENT "Sending ${BUNDLE_TARGET}.oasis32-boot to Oasis32 over serial"
        USES_TERMINAL
        VERBATIM
    )
endfunction()

# -----------------------------------------------------------------------------
# 5. Oasis32 DOS Hosted Executable Helper (Strictly Isolated to Public ABI)
# -----------------------------------------------------------------------------
# Usage:
#   oasis32_add_dos_executable(<base_name> <src1.S> [<src2.S> ...])
#
# Creates CMake targets `<base_name>-oasis32-exe` and `send_<base_name>-oasis32-exe`,
# linking a returning DOS executable at DOS_EXE_RAM_BASE (0x20010000) using
# `lib/dos/ld/dos_exe.ld.S` and generating `<base_name>.dis`, `.size.txt`,
# and CRC-32-stamped `<base_name>.oasis32-exe`.
function(oasis32_add_dos_executable BASE_NAME)
    set(TARGET_NAME "${BASE_NAME}-oasis32-exe")
    set(_sources ${ARGN})

    oasis32_preprocess_ld(
        OUTPUT_VAR   _dos_exe_ld
        TEMPLATE     "${OASIS32_ROOT}/lib/dos/ld/dos_exe.ld.S"
        OUTPUT_NAME  "${BASE_NAME}.ld"
        INCLUDE_DIRS "${OASIS32_ROOT}/include" "${OASIS32_ROOT}/lib/dos/include"
    )

    add_executable(${TARGET_NAME} ${_sources} "${_dos_exe_ld}")

    # STRICT BOUNDARY: Hosted executables link ONLY against public BIOS + DOS ABIs.
    target_link_libraries(${TARGET_NAME} PRIVATE oasis32_abi oasis32_dos_abi)

    set_target_properties(${TARGET_NAME} PROPERTIES
        OUTPUT_NAME "${BASE_NAME}"
        LINKER_LANGUAGE ASM
        SUFFIX ".elf"
        LINK_DEPENDS "${_dos_exe_ld}"
    )

    # Declared Oasis32 unprivileged RISC-V ISA (no CSR or vendor Xh3* extensions).
    target_compile_options(${TARGET_NAME} PRIVATE
        -march=rv32imac_zifencei
        -mabi=ilp32
        -g
    )

    target_link_options(${TARGET_NAME} PRIVATE
        -nostdlib
        -nostartfiles
        -nodefaultlibs
        -Wl,--build-id=none
        -Wl,--gc-sections
        -Wl,-T,${_dos_exe_ld}
        -Wl,-Map=$<TARGET_FILE:${TARGET_NAME}>.map
    )

    if (NOT Python3_EXECUTABLE)
        find_package(Python3 COMPONENTS Interpreter REQUIRED)
    endif()

    set(_patch_crc_script "${OASIS32_ROOT}/cmake/patch_image_crc.py")
    set(_size_report_script "${OASIS32_ROOT}/cmake/gen_size_report.py")
    set(_send_script "${OASIS32_ROOT}/tools/oaxf_send.py")
    set(_img_name "${BASE_NAME}.oasis32-exe")

    add_custom_command(TARGET ${TARGET_NAME} POST_BUILD
        COMMAND ${CMAKE_OBJDUMP} -h $<TARGET_FILE:${TARGET_NAME}> > $<TARGET_FILE_DIR:${TARGET_NAME}>/${BASE_NAME}.dis
        COMMAND ${CMAKE_OBJDUMP} -d $<TARGET_FILE:${TARGET_NAME}> >> $<TARGET_FILE_DIR:${TARGET_NAME}>/${BASE_NAME}.dis
        COMMAND ${CMAKE_OBJCOPY} -Obinary $<TARGET_FILE:${TARGET_NAME}> $<TARGET_FILE_DIR:${TARGET_NAME}>/${_img_name}
        COMMAND ${Python3_EXECUTABLE} "${_patch_crc_script}" $<TARGET_FILE_DIR:${TARGET_NAME}>/${_img_name}
        COMMAND ${Python3_EXECUTABLE} "${_size_report_script}"
            --elf $<TARGET_FILE:${TARGET_NAME}>
            --objdump "${CMAKE_OBJDUMP}"
            --nm "${CMAKE_NM}"
            --kind ram
            --name "${BASE_NAME}"
            --out $<TARGET_FILE_DIR:${TARGET_NAME}>/${BASE_NAME}.size.txt
        COMMENT "Generating ${BASE_NAME}.dis, .size.txt, and CRC-stamped ${_img_name} executable"
        VERBATIM
    )

    add_custom_target(send_${TARGET_NAME}
        DEPENDS ${TARGET_NAME}
        COMMAND ${Python3_EXECUTABLE} "${_send_script}" $<TARGET_FILE_DIR:${TARGET_NAME}>/${_img_name}
        COMMENT "Sending ${_img_name} to Oasis32 over serial"
        USES_TERMINAL
        VERBATIM
    )
endfunction()

# Optional Midway Core (.mw) target helpers (no-op when sibling ../midway is absent)
include("${CMAKE_CURRENT_LIST_DIR}/midway.cmake")
