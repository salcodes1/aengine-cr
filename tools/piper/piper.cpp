#include <string>

#include "slang.h"
#include "slang-com-ptr.h"
#include "slang-com-helper.h"

using namespace slang;
using Slang::ComPtr;



int main(int argc, char* argv[]) {
    ComPtr<IGlobalSession> globalSession;
    createGlobalSession(globalSession.writeRef());

    TargetDesc targetDesc;
    targetDesc.format = SLANG_GLSL;
    targetDesc.profile = globalSession->findProfile("glsl_460");

    return 0;
}