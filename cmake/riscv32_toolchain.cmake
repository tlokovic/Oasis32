# =============================================================================
# Oasis32 Bare-Metal RISC-V (RV32) Cross-Compilation Toolchain
# =============================================================================
# Configures CMake for bare-metal RV32 assembly + linker script preprocessing
# without pulling in the Raspberry Pi Pico SDK. Reuses the RISC-V GCC binaries
# installed under ~/.pico-sdk/ (or any riscv32-pico-elf / riscv32-unknown-elf
# toolchain on PATH).
# =============================================================================

set(CMAKE_SYSTEM_NAME Generic)
set(CMAKE_SYSTEM_PROCESSOR riscv32)

# Bare-metal target: skip host-executable link checks during compiler probing.
set(CMAKE_TRY_COMPILE_TARGET_TYPE STATIC_LIBRARY)

if (WIN32)
    set(_oasis_userhome "$ENV{USERPROFILE}")
else()
    set(_oasis_userhome "$ENV{HOME}")
endif()

set(_oasis_tc_hints
    "$ENV{PICO_TOOLCHAIN_PATH}/bin"
    "${_oasis_userhome}/.pico-sdk/toolchain/RISCV_PICO_2_3_1_0/bin"
)

find_program(OASIS32_GCC
    NAMES riscv32-pico-elf-gcc riscv32-unknown-elf-gcc riscv-none-elf-gcc
    HINTS ${_oasis_tc_hints}
    REQUIRED
)
get_filename_component(_oasis_tc_dir "${OASIS32_GCC}" DIRECTORY)
get_filename_component(_oasis_gcc_name "${OASIS32_GCC}" NAME_WE)
string(REGEX REPLACE "-gcc$" "" _oasis_triple "${_oasis_gcc_name}")

find_program(OASIS32_OBJCOPY
    NAMES "${_oasis_triple}-objcopy"
    HINTS "${_oasis_tc_dir}"
    REQUIRED
)
find_program(OASIS32_OBJDUMP
    NAMES "${_oasis_triple}-objdump"
    HINTS "${_oasis_tc_dir}"
    REQUIRED
)
find_program(OASIS32_NM
    NAMES "${_oasis_triple}-nm"
    HINTS "${_oasis_tc_dir}"
    REQUIRED
)

set(CMAKE_C_COMPILER   "${OASIS32_GCC}"     CACHE FILEPATH "RISC-V C preprocessor/compiler" FORCE)
set(CMAKE_ASM_COMPILER "${OASIS32_GCC}"     CACHE FILEPATH "RISC-V assembler/linker driver" FORCE)
set(CMAKE_OBJCOPY      "${OASIS32_OBJCOPY}" CACHE FILEPATH "RISC-V objcopy" FORCE)
set(CMAKE_OBJDUMP      "${OASIS32_OBJDUMP}" CACHE FILEPATH "RISC-V objdump" FORCE)
set(CMAKE_NM           "${OASIS32_NM}"      CACHE FILEPATH "RISC-V nm" FORCE)

# Allow find_program/find_package to locate host tools (Python3, picotool).
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
