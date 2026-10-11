#include <string>
#include <iostream>


#include "slang.h"
#include "slang-com-ptr.h"
#include "slang-com-helper.h"

using namespace slang;
using Slang::ComPtr;

int main(int argc, char* argv[]) {
    if(argc < 2) {
        std::cerr << "Please specify the shaders directory!\n";
        return 1;
    }

    std::string engineSearchPath = std::string(argv[1]);
    engineSearchPath += "/engine";

    const char* searchPaths[] = {argv[1], engineSearchPath.c_str()};

    ComPtr<IGlobalSession> globalSession;
    createGlobalSession(globalSession.writeRef());

    SessionDesc sessionDesc;
    {
        TargetDesc targetDesc;
        {
            targetDesc.format = SLANG_GLSL;
            targetDesc.profile = globalSession->findProfile("glsl_460");
        }

        sessionDesc.targets = &targetDesc;
        sessionDesc.targetCount = 1;

        sessionDesc.searchPaths = searchPaths;
        sessionDesc.searchPathCount = 2;
    }

    ComPtr<ISession> session;
    globalSession->createSession(sessionDesc, session.writeRef());

    ////

    IModule* engineModule = session->loadModule("engine");
    engineModule.
    return 0;
}