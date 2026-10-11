cmake_minimum_required(VERSION 3.10)

project(HelloWorld LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

find_package(slang REQUIRED)

add_executable(piper piper.cpp)

target_link_libraries(piper PRIVATE slang::slang)
