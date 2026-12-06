cmake -S . -B build
cmake --build build

build/piper ../../shaders/engine ../../shaders/bistro.slang > ../../bistro/media/pipeline.json