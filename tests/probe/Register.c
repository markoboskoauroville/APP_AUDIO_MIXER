// The test units of Probe.c inside the test program itself (nothing installed, no registrar restarted): link this file in place of
// running install.sh. Used on Marko's Mac by tests/mono/run.sh; the GitHub runner installs them, because there the app hosts them too.
#include "Probe.c"
__attribute__((constructor)) static void registerProbes(void) {
    AudioComponentDescription d = {'aufx', 'SdSt', 'MaTe', 0, 0};
    AudioComponentRegister(&d, CFSTR("Mantra Test: ProbeStereo"), 1, (AudioComponentFactoryFunction)ProbeFactory);
    d.componentSubType = 'SdMo'; AudioComponentRegister(&d, CFSTR("Mantra Test: ProbeMono"), 1, (AudioComponentFactoryFunction)ProbeFactory);
}
