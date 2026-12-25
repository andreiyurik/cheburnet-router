import { probe_and_remember } from "./runtime.uc";

exit(probe_and_remember().ok ? 0 : 1);
