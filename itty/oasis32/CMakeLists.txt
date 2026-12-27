# Itty Oasis32 compiler, VM stub, PIC `.imod` bindings, tests, and installer
# (built as a subdirectory of Oasis32/CMakeLists.txt).

if (NOT Python3_EXECUTABLE)
    find_package(Python3 COMPONENTS Interpreter REQUIRED)
endif()

# Itty PIC `.imod` native module build helper
include("${CMAKE_CURRENT_LIST_DIR}/cmake/imod.cmake")

# PIC `.imod` native extension modules installed under `/lib/itty/`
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

# OAEX runtime stub & compiler
oasis32_add_midway_executable(itty_vm_stub
    vm_stub/itty_vm_stub.mw
)
oasis32_add_midway_executable(ittyc
    ittyc/ittyc.mw
)

# Test PIC `.imod` fixture embedded into `ittytest`
itty_add_midway_imod(test_imod
    ittytest/test_imod.mw
    OUT_DIR "${CMAKE_CURRENT_BINARY_DIR}/ittytest"
)

# Test runner (embeds test_imod.imod via @incbin)
oasis32_add_midway_executable(ittytest
    ittytest/ittytest.mw
    DEPENDS "${CMAKE_CURRENT_BINARY_DIR}/ittytest/test_imod.imod"
)
add_dependencies(ittytest-oex test_imod-imod)

# -----------------------------------------------------------------------------
# Self-Extracting DOS Installer (`itty_installer-oex`)
# -----------------------------------------------------------------------------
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

set(_unpack_exe
    "${CMAKE_BINARY_DIR}/dos/tools/unpack/unpack.oex"
)

set(_itty_stage_dir "${CMAKE_CURRENT_BINARY_DIR}/itty_installer_stage")
set(_itty_pack_out  "${CMAKE_CURRENT_BINARY_DIR}/itty_install_files.opack")
set(_itty_sfx_out   "${CMAKE_CURRENT_BINARY_DIR}/itty_installer.oex")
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
"shutil.copyfile(ittyc_exe, os.path.join(stage, 'bin', 'ittyc.oex'))\n"
"shutil.copyfile(vm_stub_exe, os.path.join(stage, 'lib', 'itty', 'vm_stub.bin'))\n"
"for m in imods:\n"
"    shutil.copyfile(os.path.join(build_dir, m), os.path.join(stage, 'lib', 'itty', m))\n"
"shutil.copyfile(ittytest_exe, os.path.join(stage, 'lib', 'itty', 'ittytest.oex'))\n"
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
        "${CMAKE_CURRENT_BINARY_DIR}/ittyc.oex"
        "${CMAKE_CURRENT_BINARY_DIR}/itty_vm_stub.oex"
        "${CMAKE_CURRENT_BINARY_DIR}/ittytest.oex"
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
        ittyc-oex
        itty_vm_stub-oex
        ittytest-oex
        unpack-oex
        ${ITTY_IMOD_TARGETS}
        "${_itty_stage_py}"
        "${_unpack_exe}"
        "${OASIS32_ROOT}/tools/oasis32_pack.py"
        "${OASIS32_ROOT}/tools/pack_core.py"
        ${ITTY_PORTABLE_TESTS}
        ${ITTY_OASIS32_TESTS}
        ${ITTY_PORTABLE_HELPFILES}
        ${ITTY_OASIS32_HELPFILES}
    COMMENT "Packing itty_install_files.opack and building self-extracting itty_installer.oex"
    VERBATIM
)

add_custom_target(itty_installer-oex ALL
    DEPENDS "${_itty_sfx_out}"
)
