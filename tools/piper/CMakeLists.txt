cmake_minimum_required(VERSION 3.10)

project(HelloWorld LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)

find_package(slang REQUIRED)

add_executable(piper piper.cpp)

target_link_libraries(piper PRIVATE slang::slang)

target_include_directories(piper PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/../../external)