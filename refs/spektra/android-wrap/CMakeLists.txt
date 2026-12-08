cmake_minimum_required(VERSION 3.22.1)
project(spektralab_android LANGUAGES C CXX)
set(BUILD_TESTING OFF CACHE BOOL "" FORCE)
# Android libc++ has no std::jthread below API 30. Force-include the shim so
# the upstream engine sources stay byte-identical to the release we forked.
add_compile_options(-include ${CMAKE_CURRENT_SOURCE_DIR}/spk_android_compat.hpp)
add_subdirectory(${CMAKE_CURRENT_SOURCE_DIR}/../main/engine ${CMAKE_CURRENT_BINARY_DIR}/engine)
