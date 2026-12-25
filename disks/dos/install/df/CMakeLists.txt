oasis32_add_dos_executable(_legacy_df
    df.S
)

target_link_libraries(_legacy_df-oasis32-exe PRIVATE
    _legacy_oasis32_dos_util
)

oasis32_add_midway_executable(df
    df.mw
)
