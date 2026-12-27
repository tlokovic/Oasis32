# Itty Oasis32 compiler, VM stub, PIC `.imod` bindings, tests, and installers
# (built as a subdirectory of Oasis32/CMakeLists.txt).

if (NOT Python3_EXECUTABLE)
    find_package(Python3 COMPONENTS Interpreter REQUIRED)
endif()

# Itty PIC `.imod` native module build helper
include("${CMAKE_CURRENT_LIST_DIR}/cmake/imod.cmake")

# Legacy pure RAM-testable Itty core library (zero BIOS/DOS/OAFS dependencies)
add_library(_legacy_itty_core STATIC
    core/src/itty_gc.S
    core/src/itty_map.S
    core/src/itty_arith.S
    core/src/itty_lex.S
    core/src/itty_comp_tbl.S
    core/src/itty_parse.S
    core/src/itty_compile.S
    core/src/itty_vm.S
    core/src/itty_imod.S
    core/src/itty_stdlib.S
    core/src/itty_err.S
)
target_include_directories(_legacy_itty_core PUBLIC
    "${CMAKE_CURRENT_SOURCE_DIR}/core/include"
)
target_link_libraries(_legacy_itty_core PUBLIC
    _legacy_oasis32_path
    _legacy_oasis32_strings
)
target_compile_options(_legacy_itty_core PRIVATE
    -march=rv32imac_zifencei
    -mabi=ilp32
    -g
)

# Legacy gas/ld PIC `.imod` native extension modules
itty_add_imod(_legacy_time
    SOURCES bindings/itty_mod_time.S
)
itty_add_imod(_legacy_file
    SOURCES bindings/itty_mod_file.S
    LIBS    _legacy_oasis32_oafs _legacy_oasis32_path _legacy_oasis32_strings
)
itty_add_imod(_legacy_dos
    SOURCES bindings/itty_mod_dos.S
)
itty_add_imod(_legacy_video
    SOURCES bindings/itty_mod_video.S
)
itty_add_imod(_legacy_input
    SOURCES bindings/itty_mod_input.S
)
itty_add_imod(_legacy_misc
    SOURCES bindings/itty_mod_misc.S
)
itty_add_imod(_legacy_draw
    SOURCES bindings/itty_mod_draw.S
    LIBS    _legacy_oasis32_draw
)
itty_add_imod(_legacy_rand
    SOURCES bindings/itty_mod_rand.S
    LIBS    _legacy_oasis32_rand
)

set(_LEGACY_ITTY_IMOD_TARGETS
    _legacy_time-imod
    _legacy_file-imod
    _legacy_dos-imod
    _legacy_video-imod
    _legacy_input-imod
    _legacy_misc-imod
    _legacy_draw-imod
    _legacy_rand-imod
)

# Midway PIC `.imod` native extension modules installed under `/lib/itty/`
itty_add_midway_imod(time  bindings/itty_mod_time.mw)
itty_add_midway_imod(file  bindings/itty_mod_file.mw)
itty_add_midway_imod(dos   bindings/itty_mod_dos.mw)
itty_add_midway_imod(video bindings/itty_mod_video.mw)
itty_add_midway_imod(input bindings/itty_mod_input.mw)
itty_add_midway_imod(misc  bindings/itty_mod_misc.mw)
itty_add_midway_imod(draw  bindings/itty_mod_draw.mw)
itty_add_midway_imod(rand  bindings/itty_mod_rand.mw)

set(ITTY_IMOD_TARGETS
    time-imod
    file-imod
    dos-imod
    video-imod
    input-imod
    misc-imod
    draw-imod
    rand-imod
)

# Legacy gas/ld OAEX runtime stub & compiler
oasis32_add_dos_executable(_legacy_itty_vm_stub
    vm_stub/itty_vm_stub.S
)
target_link_libraries(_legacy_itty_vm_stub-oasis32-exe PRIVATE
    _legacy_itty_core
    _legacy_oasis32_oafs
)

oasis32_add_dos_executable(_legacy_ittyc
    ittyc/ittyc.S
)
target_link_libraries(_legacy_ittyc-oasis32-exe PRIVATE
    _legacy_itty_core
    _legacy_oasis32_oafs
)

# Midway OAEX runtime stub & compiler
oasis32_add_midway_executable(itty_vm_stub
    vm_stub/itty_vm_stub.mw
)
oasis32_add_midway_executable(ittyc
    ittyc/ittyc.mw
)

# Test PIC `.imod` fixture embedded into `ittytest`
itty_add_imod(_legacy_test_imod
    SOURCES ittytest/test_imod.S
)
itty_add_midway_imod(test_imod
    ittytest/test_imod.mw
    OUT_DIR "${CMAKE_CURRENT_BINARY_DIR}/ittytest"
)

set_source_files_properties(ittytest/itty_imod_test.S PROPERTIES
    COMPILE_OPTIONS "-Wa,-I${CMAKE_CURRENT_BINARY_DIR}"
    OBJECT_DEPENDS  "${CMAKE_CURRENT_BINARY_DIR}/_legacy_test_imod.imod"
)

oasis32_add_dos_executable(_legacy_ittytest
    ittytest/ittytest.S
    ittytest/test_sink_dos.S
    ittytest/itty_arith_test.S
    ittytest/itty_gc_test.S
    ittytest/itty_lex_test.S
    ittytest/itty_compile_test.S
    ittytest/itty_vm_test.S
    ittytest/itty_imod_test.S
    ittytest/itty_conformance.S
)
add_dependencies(_legacy_ittytest-oasis32-exe _legacy_test_imod-imod)
target_link_libraries(_legacy_ittytest-oasis32-exe PRIVATE
    _legacy_itty_core
    _legacy_oasis32_test_harness
    _legacy_oasis32_oafs
    _legacy_oasis32_glob
)

# Midway test runner (embeds test_imod.imod via @incbin)
oasis32_add_midway_executable(ittytest
    ittytest/ittytest.mw
    DEPENDS "${CMAKE_CURRENT_BINARY_DIR}/ittytest/test_imod.imod"
)
if (TARGET ittytest-oasis32-exe)
    add_dependencies(ittytest-oasis32-exe test_imod-imod)
endif()

# -----------------------------------------------------------------------------
# Legacy Self-Extracting DOS Installer (`_legacy_itty_installer-oasis32-exe`)
# -----------------------------------------------------------------------------
set(_legacy_unpack_exe
    "${CMAKE_BINARY_DIR}/dos/legacy_tools/unpack/_legacy_unpack.oasis32-exe"
)

if (NOT Python3_EXECUTABLE)
    find_package(Python3 COMPONENTS Interpreter REQUIRED)
endif()

file(GLOB ITTY_PORTABLE_HELPFILES CONFIGURE_DEPENDS
    "${CMAKE_CURRENT_LIST_DIR}/../helpfiles/*.txt"
)
file(GLOB ITTY_OASIS32_HELPFILES CONFIGURE_DEPENDS
    "${CMAKE_CURRENT_LIST_DIR}/helpfiles/*.txt"
)
file(GLOB ITTY_PORTABLE_TESTS CONFIGURE_DEPENDS
    "${CMAKE_CURRENT_LIST_DIR}/../ittytests/*.ittytest"
)
file(GLOB ITTY_OASIS32_TESTS CONFIGURE_DEPENDS
    "${CMAKE_CURRENT_LIST_DIR}/ittytests/*.ittytest"
)

set(_legacy_itty_stage_dir "${CMAKE_CURRENT_BINARY_DIR}/_legacy_itty_installer_stage")
set(_legacy_itty_pack_out  "${CMAKE_CURRENT_BINARY_DIR}/_legacy_itty_install_files.oasis32-pack")
set(_legacy_itty_sfx_out   "${CMAKE_CURRENT_BINARY_DIR}/_legacy_itty_installer.oasis32-exe")
set(_legacy_itty_stage_py  "${CMAKE_CURRENT_BINARY_DIR}/stage_legacy_itty_installer.py")

file(WRITE "${_legacy_itty_stage_py}"
"import os, shutil, sys\n"
"stage, ittyc_exe, vm_stub_exe, ittytest_exe, build_dir, tests_dir_a, tests_dir_b, help_dir_a, help_dir_b = sys.argv[1:10]\n"
"imods = sys.argv[10:]\n"
"if os.path.exists(stage):\n"
"    shutil.rmtree(stage)\n"
"for sub in ('bin', 'lib/itty', 'lib/itty/tests', 'lib/helpfiles'):\n"
"    os.makedirs(os.path.join(stage, sub), exist_ok=True)\n"
"def copy_lf(src, dst):\n"
"    with open(src, 'rb') as f:\n"
"        data = f.read().replace(b'\\r\\n', b'\\n')\n"
"    with open(dst, 'wb') as f:\n"
"        f.write(data)\n"
"shutil.copyfile(ittyc_exe, os.path.join(stage, 'bin', 'ittyc'))\n"
"shutil.copyfile(vm_stub_exe, os.path.join(stage, 'lib', 'itty', 'vm_stub.bin'))\n"
"for m in imods:\n"
"    dst_name = m[8:] if m.startswith('_legacy_') else m\n"
"    shutil.copyfile(os.path.join(build_dir, m), os.path.join(stage, 'lib', 'itty', dst_name))\n"
"shutil.copyfile(ittytest_exe, os.path.join(stage, 'lib', 'itty', 'ittytest'))\n"
"for tdir in (tests_dir_a, tests_dir_b):\n"
"    if os.path.isdir(tdir):\n"
"        for name in sorted(os.listdir(tdir)):\n"
"            if name.endswith('.ittytest'):\n"
"                copy_lf(os.path.join(tdir, name), os.path.join(stage, 'lib', 'itty', 'tests', name))\n"
"for hdir in (help_dir_a, help_dir_b):\n"
"    for name in sorted(os.listdir(hdir)):\n"
"        if name.endswith('.txt'):\n"
"            copy_lf(os.path.join(hdir, name), os.path.join(stage, 'lib', 'helpfiles', name))\n"
)

add_custom_command(
    OUTPUT "${_legacy_itty_sfx_out}" "${_legacy_itty_pack_out}"
    COMMAND ${Python3_EXECUTABLE} "${_legacy_itty_stage_py}"
        "${_legacy_itty_stage_dir}"
        "$<TARGET_FILE_DIR:_legacy_ittyc-oasis32-exe>/_legacy_ittyc.oasis32-exe"
        "$<TARGET_FILE_DIR:_legacy_itty_vm_stub-oasis32-exe>/_legacy_itty_vm_stub.oasis32-exe"
        "$<TARGET_FILE_DIR:_legacy_ittytest-oasis32-exe>/_legacy_ittytest.oasis32-exe"
        "${CMAKE_CURRENT_BINARY_DIR}"
        "${CMAKE_CURRENT_LIST_DIR}/../ittytests"
        "${CMAKE_CURRENT_LIST_DIR}/ittytests"
        "${CMAKE_CURRENT_LIST_DIR}/../helpfiles"
        "${CMAKE_CURRENT_LIST_DIR}/helpfiles"
        _legacy_time.imod _legacy_file.imod _legacy_dos.imod _legacy_video.imod _legacy_input.imod _legacy_misc.imod _legacy_draw.imod _legacy_rand.imod
    COMMAND ${Python3_EXECUTABLE} "${OASIS32_ROOT}/tools/oasis32_pack.py"
        -r "${_legacy_itty_stage_dir}" "${_legacy_itty_pack_out}"
    COMMAND ${Python3_EXECUTABLE} -c
        "import sys; open(sys.argv[3],'wb').write(open(sys.argv[1],'rb').read()+open(sys.argv[2],'rb').read())"
        "${_legacy_unpack_exe}" "${_legacy_itty_pack_out}" "${_legacy_itty_sfx_out}"
    DEPENDS
        _legacy_ittyc-oasis32-exe
        _legacy_itty_vm_stub-oasis32-exe
        _legacy_ittytest-oasis32-exe
        _legacy_unpack-oasis32-exe
        ${_LEGACY_ITTY_IMOD_TARGETS}
        "${_legacy_itty_stage_py}"
        "${OASIS32_ROOT}/tools/oasis32_pack.py"
        "${OASIS32_ROOT}/tools/pack_core.py"
        ${ITTY_PORTABLE_TESTS}
        ${ITTY_OASIS32_TESTS}
        ${ITTY_PORTABLE_HELPFILES}
        ${ITTY_OASIS32_HELPFILES}
    COMMENT "Packing _legacy_itty_install_files.oasis32-pack and building self-extracting _legacy_itty_installer.oasis32-exe"
    VERBATIM
)

add_custom_target(_legacy_itty_installer-oasis32-exe ALL
    DEPENDS "${_legacy_itty_sfx_out}"
)

# -----------------------------------------------------------------------------
# Midway Self-Extracting DOS Installer (`itty_installer-oasis32-exe`)
# -----------------------------------------------------------------------------
if (OASIS32_HAS_MIDWAY)
    set(_unpack_exe
        "${CMAKE_BINARY_DIR}/dos/tools/unpack/unpack.oasis32-exe"
    )

    set(_itty_stage_dir "${CMAKE_CURRENT_BINARY_DIR}/itty_installer_stage")
    set(_itty_pack_out  "${CMAKE_CURRENT_BINARY_DIR}/itty_install_files.oasis32-pack")
    set(_itty_sfx_out   "${CMAKE_CURRENT_BINARY_DIR}/itty_installer.oasis32-exe")
    set(_itty_stage_py  "${CMAKE_CURRENT_BINARY_DIR}/stage_itty_installer.py")

    file(WRITE "${_itty_stage_py}"
"import os, shutil, sys\n"
"stage, ittyc_exe, vm_stub_exe, ittytest_exe, build_dir, tests_dir_a, tests_dir_b, help_dir_a, help_dir_b = sys.argv[1:10]\n"
"imods = sys.argv[10:]\n"
"if os.path.exists(stage):\n"
"    shutil.rmtree(stage)\n"
"for sub in ('bin', 'lib/itty', 'lib/itty/tests', 'lib/helpfiles'):\n"
"    os.makedirs(os.path.join(stage, sub), exist_ok=True)\n"
"def copy_lf(src, dst):\n"
"    with open(src, 'rb') as f:\n"
"        data = f.read().replace(b'\\r\\n', b'\\n')\n"
"    with open(dst, 'wb') as f:\n"
"        f.write(data)\n"
"shutil.copyfile(ittyc_exe, os.path.join(stage, 'bin', 'ittyc'))\n"
"shutil.copyfile(vm_stub_exe, os.path.join(stage, 'lib', 'itty', 'vm_stub.bin'))\n"
"for m in imods:\n"
"    shutil.copyfile(os.path.join(build_dir, m), os.path.join(stage, 'lib', 'itty', m))\n"
"shutil.copyfile(ittytest_exe, os.path.join(stage, 'lib', 'itty', 'ittytest'))\n"
"for tdir in (tests_dir_a, tests_dir_b):\n"
"    if os.path.isdir(tdir):\n"
"        for name in sorted(os.listdir(tdir)):\n"
"            if name.endswith('.ittytest'):\n"
"                copy_lf(os.path.join(tdir, name), os.path.join(stage, 'lib', 'itty', 'tests', name))\n"
"for hdir in (help_dir_a, help_dir_b):\n"
"    for name in sorted(os.listdir(hdir)):\n"
"        if name.endswith('.txt'):\n"
"            copy_lf(os.path.join(hdir, name), os.path.join(stage, 'lib', 'helpfiles', name))\n"
    )

    add_custom_command(
        OUTPUT "${_itty_sfx_out}" "${_itty_pack_out}"
        COMMAND ${Python3_EXECUTABLE} "${_itty_stage_py}"
            "${_itty_stage_dir}"
            "${CMAKE_CURRENT_BINARY_DIR}/ittyc.oasis32-exe"
            "${CMAKE_CURRENT_BINARY_DIR}/itty_vm_stub.oasis32-exe"
            "${CMAKE_CURRENT_BINARY_DIR}/ittytest.oasis32-exe"
            "${CMAKE_CURRENT_BINARY_DIR}"
            "${CMAKE_CURRENT_LIST_DIR}/../ittytests"
            "${CMAKE_CURRENT_LIST_DIR}/ittytests"
            "${CMAKE_CURRENT_LIST_DIR}/../helpfiles"
            "${CMAKE_CURRENT_LIST_DIR}/helpfiles"
            time.imod file.imod dos.imod video.imod input.imod misc.imod draw.imod rand.imod
        COMMAND ${Python3_EXECUTABLE} "${OASIS32_ROOT}/tools/oasis32_pack.py"
            -r "${_itty_stage_dir}" "${_itty_pack_out}"
        COMMAND ${Python3_EXECUTABLE} -c
            "import sys; open(sys.argv[3],'wb').write(open(sys.argv[1],'rb').read()+open(sys.argv[2],'rb').read())"
            "${_unpack_exe}" "${_itty_pack_out}" "${_itty_sfx_out}"
        DEPENDS
            ittyc-oasis32-exe
            itty_vm_stub-oasis32-exe
            ittytest-oasis32-exe
            unpack-oasis32-exe
            ${ITTY_IMOD_TARGETS}
            "${_itty_stage_py}"
            "${_unpack_exe}"
            "${OASIS32_ROOT}/tools/oasis32_pack.py"
            "${OASIS32_ROOT}/tools/pack_core.py"
            ${ITTY_PORTABLE_TESTS}
            ${ITTY_OASIS32_TESTS}
            ${ITTY_PORTABLE_HELPFILES}
            ${ITTY_OASIS32_HELPFILES}
        COMMENT "Packing itty_install_files.oasis32-pack and building self-extracting itty_installer.oasis32-exe"
        VERBATIM
    )

    add_custom_target(itty_installer-oasis32-exe ALL
        DEPENDS "${_itty_sfx_out}"
    )
endif()
