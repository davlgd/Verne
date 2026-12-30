module meta

import v.vmod

fn test_the_version_is_the_one_of_v_mod() {
	manifest := vmod.decode(@VMOD_FILE)!
	assert manifest.version == version
}
