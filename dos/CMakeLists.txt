# =============================================================================
# Oasis32 DOS Kernel, Tools & Install Bundles (`dos/`)
# =============================================================================

# Legacy gas/ld DOS ABI & helper libraries (`oasis32_dos_abi`, `_legacy_oasis32_dos_*`)
add_subdirectory(legacy_lib)

# Legacy gas/ld DOS kernel (`_legacy_dos_kernel_only-oasis32-boot`)
oasis32_add_disk_executable(_legacy_dos
    KERNEL_ONLY
    LINKER_SCRIPT "${CMAKE_CURRENT_SOURCE_DIR}/legacy/dos.ld.S"
    LD_INCLUDE_DIRS
        "${CMAKE_CURRENT_SOURCE_DIR}/legacy"
        "${CMAKE_CURRENT_SOURCE_DIR}/legacy_lib/include"
    SOURCES
        legacy/main.S
        legacy/console.S
        legacy/prompt.S
        legacy/ui.S
        legacy/disk.S
        legacy/cmd.S
        legacy/launch.S
        legacy/syscall.S
)

target_include_directories(_legacy_dos_kernel_only-oasis32-boot PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/legacy")
target_link_libraries(_legacy_dos_kernel_only-oasis32-boot PRIVATE oasis32_dos_abi _legacy_oasis32_dos_util _legacy_oasis32_oafs _legacy_oasis32_path _legacy_oasis32_strings)

# Legacy gas/ld DOS tools (`dos/legacy_tools/*`)
add_subdirectory(legacy_tools/cat)
add_subdirectory(legacy_tools/cls)
add_subdirectory(legacy_tools/cp)
add_subdirectory(legacy_tools/df)
add_subdirectory(legacy_tools/dl)
add_subdirectory(legacy_tools/ed)
add_subdirectory(legacy_tools/er)
add_subdirectory(legacy_tools/font)
add_subdirectory(legacy_tools/fontedit)
add_subdirectory(legacy_tools/help)
add_subdirectory(legacy_tools/ls)
add_subdirectory(legacy_tools/mkdir)
add_subdirectory(legacy_tools/mv)
add_subdirectory(legacy_tools/pack)
add_subdirectory(legacy_tools/page)
add_subdirectory(legacy_tools/rm)
add_subdirectory(legacy_tools/rmdir)
add_subdirectory(legacy_tools/serialstat)
add_subdirectory(legacy_tools/serialterm)
add_subdirectory(legacy_tools/touch)
add_subdirectory(legacy_tools/ul)
add_subdirectory(legacy_tools/unpack)

# Midway DOS tools (`dos/tools/*`)
if (OASIS32_HAS_MIDWAY)
    add_subdirectory(tools/cat)
    add_subdirectory(tools/cls)
    add_subdirectory(tools/cp)
    add_subdirectory(tools/df)
    add_subdirectory(tools/dl)
    add_subdirectory(tools/ed)
    add_subdirectory(tools/er)
    add_subdirectory(tools/font)
    add_subdirectory(tools/fontedit)
    add_subdirectory(tools/help)
    add_subdirectory(tools/ls)
    add_subdirectory(tools/mkdir)
    add_subdirectory(tools/mv)
    add_subdirectory(tools/pack)
    add_subdirectory(tools/rm)
    add_subdirectory(tools/rmdir)
    add_subdirectory(tools/serialstat)
    add_subdirectory(tools/serialterm)
    add_subdirectory(tools/touch)
    add_subdirectory(tools/ul)
    add_subdirectory(tools/unpack)
endif()

# Audit on-system helpfiles (pure ASCII, <= 80 cols, zero dangling/orphan links)
find_package(Python3 COMPONENTS Interpreter REQUIRED)
file(GLOB DOS_HELPFILES CONFIGURE_DEPENDS "${OASIS32_ROOT}/docs/helpfiles/*.txt")
set(_helpfiles_audit_stamp "${CMAKE_CURRENT_BINARY_DIR}/helpfiles_audit.stamp")
add_custom_command(
    OUTPUT "${_helpfiles_audit_stamp}"
    COMMAND ${Python3_EXECUTABLE} "${OASIS32_ROOT}/cmake/audit_helpfiles.py"
        "${OASIS32_ROOT}/docs/helpfiles"
        --stamp "${_helpfiles_audit_stamp}"
    DEPENDS
        "${OASIS32_ROOT}/cmake/audit_helpfiles.py"
        ${DOS_HELPFILES}
    COMMENT "Auditing docs/helpfiles/*.txt (ASCII, <= 80 cols, links, reachability)"
    VERBATIM
)
add_custom_target(dos_audit_helpfiles DEPENDS "${_helpfiles_audit_stamp}")

# Shared install volume contents (used by both `_legacy_dos` and `dos` bundles)
set(_DOS_INSTALL_DIRS
    /bin
    /lib
    /tmp
    /dos
    /dos/assets
    /dos/helpfiles
    /dos/bin
)
set(_LEGACY_DOS_INSTALL_FILES
    "/dos/bin/cat|$<TARGET_FILE_DIR:_legacy_cat-oasis32-exe>/_legacy_cat.oasis32-exe"
    "/dos/bin/cls|$<TARGET_FILE_DIR:_legacy_cls-oasis32-exe>/_legacy_cls.oasis32-exe"
    "/dos/bin/cp|$<TARGET_FILE_DIR:_legacy_cp-oasis32-exe>/_legacy_cp.oasis32-exe"
    "/dos/bin/df|$<TARGET_FILE_DIR:_legacy_df-oasis32-exe>/_legacy_df.oasis32-exe"
    "/dos/bin/dl|$<TARGET_FILE_DIR:_legacy_dl-oasis32-exe>/_legacy_dl.oasis32-exe"
    "/dos/bin/ed|$<TARGET_FILE_DIR:_legacy_ed-oasis32-exe>/_legacy_ed.oasis32-exe"
    "/dos/bin/er|$<TARGET_FILE_DIR:_legacy_er-oasis32-exe>/_legacy_er.oasis32-exe"
    "/dos/bin/font|$<TARGET_FILE_DIR:_legacy_font-oasis32-exe>/_legacy_font.oasis32-exe"
    "/dos/bin/fontedit|$<TARGET_FILE_DIR:_legacy_fontedit-oasis32-exe>/_legacy_fontedit.oasis32-exe"
    "/dos/bin/help|$<TARGET_FILE_DIR:_legacy_help-oasis32-exe>/_legacy_help.oasis32-exe"
    "/dos/bin/ls|$<TARGET_FILE_DIR:_legacy_ls-oasis32-exe>/_legacy_ls.oasis32-exe"
    "/dos/bin/mkdir|$<TARGET_FILE_DIR:_legacy_mkdir-oasis32-exe>/_legacy_mkdir.oasis32-exe"
    "/dos/bin/mv|$<TARGET_FILE_DIR:_legacy_mv-oasis32-exe>/_legacy_mv.oasis32-exe"
    "/dos/bin/pack|$<TARGET_FILE_DIR:_legacy_pack-oasis32-exe>/_legacy_pack.oasis32-exe"
    "/dos/bin/page|$<TARGET_FILE_DIR:_legacy_page-oasis32-exe>/_legacy_page.oasis32-exe"
    "/dos/bin/rm|$<TARGET_FILE_DIR:_legacy_rm-oasis32-exe>/_legacy_rm.oasis32-exe"
    "/dos/bin/rmdir|$<TARGET_FILE_DIR:_legacy_rmdir-oasis32-exe>/_legacy_rmdir.oasis32-exe"
    "/dos/bin/serialstat|$<TARGET_FILE_DIR:_legacy_serialstat-oasis32-exe>/_legacy_serialstat.oasis32-exe"
    "/dos/bin/serialterm|$<TARGET_FILE_DIR:_legacy_serialterm-oasis32-exe>/_legacy_serialterm.oasis32-exe"
    "/dos/bin/touch|$<TARGET_FILE_DIR:_legacy_touch-oasis32-exe>/_legacy_touch.oasis32-exe"
    "/dos/bin/ul|$<TARGET_FILE_DIR:_legacy_ul-oasis32-exe>/_legacy_ul.oasis32-exe"
    "/dos/bin/unpack|$<TARGET_FILE_DIR:_legacy_unpack-oasis32-exe>/_legacy_unpack.oasis32-exe"
)
set(_DOS_INSTALL_TEXT_FILES
    "/dos/assets/banner.txt|${CMAKE_CURRENT_SOURCE_DIR}/private/banner.txt"
)
set(_DOS_INSTALL_GLOB_TEXT_FILES
    "/dos/helpfiles|${OASIS32_ROOT}/docs/helpfiles/*.txt"
)
set(_LEGACY_DOS_INSTALL_DEPENDS
    dos_audit_helpfiles
    _legacy_cat-oasis32-exe
    _legacy_cls-oasis32-exe
    _legacy_cp-oasis32-exe
    _legacy_df-oasis32-exe
    _legacy_dl-oasis32-exe
    _legacy_ed-oasis32-exe
    _legacy_er-oasis32-exe
    _legacy_font-oasis32-exe
    _legacy_fontedit-oasis32-exe
    _legacy_help-oasis32-exe
    _legacy_ls-oasis32-exe
    _legacy_mkdir-oasis32-exe
    _legacy_mv-oasis32-exe
    _legacy_pack-oasis32-exe
    _legacy_page-oasis32-exe
    _legacy_rm-oasis32-exe
    _legacy_rmdir-oasis32-exe
    _legacy_serialstat-oasis32-exe
    _legacy_serialterm-oasis32-exe
    _legacy_touch-oasis32-exe
    _legacy_ul-oasis32-exe
    _legacy_unpack-oasis32-exe
)

# Legacy gas/ld DOS bundle (`_legacy_dos_kernel_only-oasis32-boot` + `_legacy_dos_bundle-oasis32-boot`)
oasis32_add_install_bundle(
    TARGET _legacy_dos
    SUPER_LBA 128
    MAX_END_LBA 65536
    LABEL "DOS_INSTALL"
    DIRS ${_DOS_INSTALL_DIRS}
    FILES ${_LEGACY_DOS_INSTALL_FILES}
    TEXT_FILES ${_DOS_INSTALL_TEXT_FILES}
    GLOB_TEXT_FILES ${_DOS_INSTALL_GLOB_TEXT_FILES}
    DEPENDS ${_LEGACY_DOS_INSTALL_DEPENDS}
)

# -----------------------------------------------------------------------------
# Midway DOS Kernel (`dos_kernel_only-oasis32-boot` + `dos_bundle-oasis32-boot`)
# -----------------------------------------------------------------------------
if (OASIS32_HAS_MIDWAY)
    set(_DOS_INSTALL_FILES
        "/dos/bin/cat|${CMAKE_CURRENT_BINARY_DIR}/tools/cat/cat.oasis32-exe"
        "/dos/bin/cls|${CMAKE_CURRENT_BINARY_DIR}/tools/cls/cls.oasis32-exe"
        "/dos/bin/cp|${CMAKE_CURRENT_BINARY_DIR}/tools/cp/cp.oasis32-exe"
        "/dos/bin/df|${CMAKE_CURRENT_BINARY_DIR}/tools/df/df.oasis32-exe"
        "/dos/bin/dl|${CMAKE_CURRENT_BINARY_DIR}/tools/dl/dl.oasis32-exe"
        "/dos/bin/ed|${CMAKE_CURRENT_BINARY_DIR}/tools/ed/ed.oasis32-exe"
        "/dos/bin/er|${CMAKE_CURRENT_BINARY_DIR}/tools/er/er.oasis32-exe"
        "/dos/bin/font|${CMAKE_CURRENT_BINARY_DIR}/tools/font/font.oasis32-exe"
        "/dos/bin/fontedit|${CMAKE_CURRENT_BINARY_DIR}/tools/fontedit/fontedit.oasis32-exe"
        "/dos/bin/help|${CMAKE_CURRENT_BINARY_DIR}/tools/help/help.oasis32-exe"
        "/dos/bin/ls|${CMAKE_CURRENT_BINARY_DIR}/tools/ls/ls.oasis32-exe"
        "/dos/bin/mkdir|${CMAKE_CURRENT_BINARY_DIR}/tools/mkdir/mkdir.oasis32-exe"
        "/dos/bin/mv|${CMAKE_CURRENT_BINARY_DIR}/tools/mv/mv.oasis32-exe"
        "/dos/bin/pack|${CMAKE_CURRENT_BINARY_DIR}/tools/pack/pack.oasis32-exe"
        "/dos/bin/rm|${CMAKE_CURRENT_BINARY_DIR}/tools/rm/rm.oasis32-exe"
        "/dos/bin/rmdir|${CMAKE_CURRENT_BINARY_DIR}/tools/rmdir/rmdir.oasis32-exe"
        "/dos/bin/serialstat|${CMAKE_CURRENT_BINARY_DIR}/tools/serialstat/serialstat.oasis32-exe"
        "/dos/bin/serialterm|${CMAKE_CURRENT_BINARY_DIR}/tools/serialterm/serialterm.oasis32-exe"
        "/dos/bin/touch|${CMAKE_CURRENT_BINARY_DIR}/tools/touch/touch.oasis32-exe"
        "/dos/bin/ul|${CMAKE_CURRENT_BINARY_DIR}/tools/ul/ul.oasis32-exe"
        "/dos/bin/unpack|${CMAKE_CURRENT_BINARY_DIR}/tools/unpack/unpack.oasis32-exe"
    )
    set(_DOS_INSTALL_DEPENDS
        dos_audit_helpfiles
        cat-oasis32-exe
        cls-oasis32-exe
        cp-oasis32-exe
        df-oasis32-exe
        dl-oasis32-exe
        ed-oasis32-exe
        er-oasis32-exe
        font-oasis32-exe
        fontedit-oasis32-exe
        help-oasis32-exe
        ls-oasis32-exe
        mkdir-oasis32-exe
        mv-oasis32-exe
        pack-oasis32-exe
        rm-oasis32-exe
        rmdir-oasis32-exe
        serialstat-oasis32-exe
        serialterm-oasis32-exe
        touch-oasis32-exe
        ul-oasis32-exe
        unpack-oasis32-exe
    )

    set(_DOS_MW_INSTALL_DIRS
        ${_DOS_INSTALL_DIRS}
        /dos/lib
        /dos/lib/bios
        /dos/lib/dos
        /dos/lib/glob
        /dos/lib/textbuf
    )
    set(_DOS_MW_INSTALL_TEXT_FILES
        ${_DOS_INSTALL_TEXT_FILES}
    )
    file(GLOB_RECURSE _DOS_LIB_MW_FILES CONFIGURE_DEPENDS "${OASIS32_ROOT}/lib/*.mw")
    foreach(_lib_mw IN LISTS _DOS_LIB_MW_FILES)
        file(RELATIVE_PATH _lib_rel "${OASIS32_ROOT}/lib" "${_lib_mw}")
        if (_lib_rel MATCHES "^test_harness/" OR _lib_rel MATCHES "_test\\.mw$")
            continue()
        endif()
        list(APPEND _DOS_MW_INSTALL_TEXT_FILES "/dos/lib/${_lib_rel}|${_lib_mw}")
    endforeach()

    oasis32_add_midway_boot(dos
        private/dos_main.mw
        KERNEL_ONLY
    )

    oasis32_add_install_bundle(
        TARGET dos
        SUPER_LBA 128
        MAX_END_LBA 65536
        LABEL "DOS_INSTALL"
        DIRS ${_DOS_MW_INSTALL_DIRS}
        FILES ${_DOS_INSTALL_FILES}
        TEXT_FILES ${_DOS_MW_INSTALL_TEXT_FILES}
        GLOB_TEXT_FILES ${_DOS_INSTALL_GLOB_TEXT_FILES}
        DEPENDS ${_DOS_INSTALL_DEPENDS}
    )
endif()
