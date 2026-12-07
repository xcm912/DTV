cmake_minimum_required(VERSION 3.15)
project(dtv_hiker_js LANGUAGES C)
if(ANDROID)
  add_subdirectory(../catpaw "${CMAKE_CURRENT_BINARY_DIR}/catpaw")
endif()

set(QUICKJS_DIR quickjs-0.12.1)
add_library(dtv_hiker_js SHARED
  hiker_js.c
  ${QUICKJS_DIR}/dtoa.c
  ${QUICKJS_DIR}/libregexp.c
  ${QUICKJS_DIR}/libunicode.c
  ${QUICKJS_DIR}/quickjs.c
)
target_include_directories(dtv_hiker_js PRIVATE ${QUICKJS_DIR})
target_compile_features(dtv_hiker_js PRIVATE c_std_11)
target_compile_definitions(dtv_hiker_js PRIVATE _GNU_SOURCE)
set_target_properties(dtv_hiker_js PROPERTIES C_VISIBILITY_PRESET hidden)
if(WIN32)
  target_compile_definitions(dtv_hiker_js PRIVATE WIN32_LEAN_AND_MEAN _WIN32_WINNT=0x0601)
  add_executable(dtv_hiker_worker hiker_worker.c)
  target_link_libraries(dtv_hiker_worker PRIVATE dtv_hiker_js)
  # Match upstream QuickJS-NG's Windows interpreter stack reservation.
  if(MSVC)
    target_link_options(dtv_hiker_worker PRIVATE /STACK:8388608)
  else()
    target_link_options(dtv_hiker_worker PRIVATE -Wl,--stack,8388608)
  endif()
endif()
if(MSVC AND CMAKE_C_COMPILER_ID STREQUAL "MSVC")
  target_compile_options(dtv_hiker_js PRIVATE /experimental:c11atomics)
endif()
if(NOT WIN32)
  find_package(Threads REQUIRED)
  target_link_libraries(dtv_hiker_js PRIVATE Threads::Threads m)
endif()

