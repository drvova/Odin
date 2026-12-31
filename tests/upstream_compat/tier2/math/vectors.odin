// The vectors of upstream for f64 and f32: tests/core/math/test_core_math.odin and test_core_math_fixes.odin.
package main

import "core:fmt"
import "math"

Tally :: struct {
	checked, failed: int,
}

expect :: proc(inout t: Tally, ok: bool) {
	t.checked += 1
	if !ok {
		t.failed += 1
	}
}

report :: proc(name: string, t: Tally) -> int {
	fmt.println(name, t.checked, t.failed)
	return t.failed
}

same_f64 :: proc(got, want: f64) -> bool {
	if math.is_nan_f64(want) {
		return math.is_nan_f64(got)
	}
	return got == want && math.sign_bit_f64(got) == math.sign_bit_f64(want)
}
same_f32 :: proc(got, want: f32) -> bool {
	if math.is_nan_f32(want) {
		return math.is_nan_f32(got)
	}
	return got == want && math.sign_bit_f32(got) == math.sign_bit_f32(want)
}

within_ulps_f64 :: proc(got, want: f64, max_ulps: i64 = 2) -> bool {
	if math.is_nan_f64(want) || math.is_inf_f64(want) || want == 0 {
		return same_f64(got, want)
	}
	if math.is_nan_f64(got) || math.is_inf_f64(got) || math.sign_bit_f64(got) != math.sign_bit_f64(want) {
		return false
	}
	g, w := i64(math.f64_bits(abs(got))), i64(math.f64_bits(abs(want)))
	return abs(g-w) <= max_ulps
}
within_ulps_f32 :: proc(got, want: f32, max_ulps: i64 = 2) -> bool {
	if math.is_nan_f32(want) || math.is_inf_f32(want) || want == 0 {
		return same_f32(got, want)
	}
	if math.is_nan_f32(got) || math.is_inf_f32(got) || math.sign_bit_f32(got) != math.sign_bit_f32(want) {
		return false
	}
	g, w := i64(math.f32_bits(abs(got))), i64(math.f32_bits(abs(want)))
	return abs(g-w) <= max_ulps
}

tolerance :: proc(a, b, e: f64) -> bool {
	// Multiplying by e here can underflow denormal values to zero.
	// Check a==b so that at least if a and b are small and identical
	// we say they match.
	if a == b {
		return true
	}
	e := e
	d := a - b
	if d < 0 {
		d = -d
	}

	// note: b is correct (expected) value, a is actual value.
	// make error tolerance a fraction of b, not a.
	if b != 0 {
		e = e * b
		if e < 0 {
			e = -e
		}
	}
	return d < e
}
close     :: proc(a, b: f64) -> bool { return tolerance(a, b, 1e-9) }
veryclose :: proc(a, b: f64) -> bool { return tolerance(a, b, 4e-14) }
alike :: proc(a, b: f64) -> bool {
	switch {
	case math.is_nan_f64(a) && math.is_nan_f64(b):
		return true
	case a == b:
		return math.sign_bit_f64(a) == math.sign_bit_f64(b)
	}
	return false
}

@(rodata)
vf := [10]f64{
	4.9790119248836735e+00,
	7.7388724745781045e+00,
	-2.7688005719200159e-01,
	-5.0106036182710749e+00,
	9.6362937071984173e+00,
	2.9263772392439646e+00,
	5.2290834314593066e+00,
	2.7279399104360102e+00,
	1.8253080916808550e+00,
	-8.6859247685756013e+00,
}

// The expected results below were computed by the high precision calculators at https://keisan.casio.com/.
@(rodata)
acos := [10]f64{
	1.0496193546107222142571536e+00,
	6.8584012813664425171660692e-01,
	1.5984878714577160325521819e+00,
	2.0956199361475859327461799e+00,
	2.7053008467824138592616927e-01,
	1.2738121680361776018155625e+00,
	1.0205369421140629186287407e+00,
	1.2945003481781246062157835e+00,
	1.3872364345374451433846657e+00,
	2.6231510803970463967294145e+00,
}
@(rodata)
acosh := [10]f64{
	2.4743347004159012494457618e+00,
	2.8576385344292769649802701e+00,
	7.2796961502981066190593175e-01,
	2.4796794418831451156471977e+00,
	3.0552020742306061857212962e+00,
	2.044238592688586588942468e+00,
	2.5158701513104513595766636e+00,
	1.99050839282411638174299e+00,
	1.6988625798424034227205445e+00,
	2.9611454842470387925531875e+00,
}
@(rodata)
asin := [10]f64{
	5.2117697218417440497416805e-01,
	8.8495619865825236751471477e-01,
	-02.769154466281941332086016e-02,
	-5.2482360935268931351485822e-01,
	1.3002662421166552333051524e+00,
	2.9698415875871901741575922e-01,
	5.5025938468083370060258102e-01,
	2.7629597861677201301553823e-01,
	1.83559892257451475846656e-01,
	-1.0523547536021497774980928e+00,
}
@(rodata)
asinh := [10]f64{
	2.3083139124923523427628243e+00,
	2.743551594301593620039021e+00,
	-2.7345908534880091229413487e-01,
	-2.3145157644718338650499085e+00,
	2.9613652154015058521951083e+00,
	1.7949041616585821933067568e+00,
	2.3564032905983506405561554e+00,
	1.7287118790768438878045346e+00,
	1.3626658083714826013073193e+00,
	-2.8581483626513914445234004e+00,
}
@(rodata)
atan := [10]f64{
	1.372590262129621651920085e+00,
	1.442290609645298083020664e+00,
	-2.7011324359471758245192595e-01,
	-1.3738077684543379452781531e+00,
	1.4673921193587666049154681e+00,
	1.2415173565870168649117764e+00,
	1.3818396865615168979966498e+00,
	1.2194305844639670701091426e+00,
	1.0696031952318783760193244e+00,
	-1.4561721938838084990898679e+00,
}
@(rodata)
atanh := [10]f64{
	5.4651163712251938116878204e-01,
	1.0299474112843111224914709e+00,
	-2.7695084420740135145234906e-02,
	-5.5072096119207195480202529e-01,
	1.9943940993171843235906642e+00,
	3.01448604578089708203017e-01,
	5.8033427206942188834370595e-01,
	2.7987997499441511013958297e-01,
	1.8459947964298794318714228e-01,
	-1.3273186910532645867272502e+00,
}
@(rodata)
atan2 := [10]f64{
	1.1088291730037004444527075e+00,
	9.1218183188715804018797795e-01,
	1.5984772603216203736068915e+00,
	2.0352918654092086637227327e+00,
	8.0391819139044720267356014e-01,
	1.2861075249894661588866752e+00,
	1.0889904479131695712182587e+00,
	1.3044821793397925293797357e+00,
	1.3902530903455392306872261e+00,
	2.2859857424479142655411058e+00,
}
@(rodata)
cos := [10]f64{
	2.634752140995199110787593e-01,
	1.148551260848219865642039e-01,
	9.6191297325640768154550453e-01,
	2.938141150061714816890637e-01,
	-9.777138189897924126294461e-01,
	-9.7693041344303219127199518e-01,
	4.940088096948647263961162e-01,
	-9.1565869021018925545016502e-01,
	-2.517729313893103197176091e-01,
	-7.39241351595676573201918e-01,
}

// Results for 1e5 * Pi + vf[i]
@(rodata)
cosLarge := [10]f64{
	2.634752141185559426744e-01,
	1.14855126055543100712e-01,
	9.61912973266488928113e-01,
	2.9381411499556122552e-01,
	-9.777138189880161924641e-01,
	-9.76930413445147608049e-01,
	4.940088097314976789841e-01,
	-9.15658690217517835002e-01,
	-2.51772931436786954751e-01,
	-7.3924135157173099849e-01,
}

@(rodata)
cosh := [10]f64{
	7.2668796942212842775517446e+01,
	1.1479413465659254502011135e+03,
	1.0385767908766418550935495e+00,
	7.5000957789658051428857788e+01,
	7.655246669605357888468613e+03,
	9.3567491758321272072888257e+00,
	9.331351599270605471131735e+01,
	7.6833430994624643209296404e+00,
	3.1829371625150718153881164e+00,
	2.9595059261916188501640911e+03,
}

@(rodata)
sin := [10]f64{
	-9.6466616586009283766724726e-01,
	9.9338225271646545763467022e-01,
	-2.7335587039794393342449301e-01,
	9.5586257685042792878173752e-01,
	-2.099421066779969164496634e-01,
	2.135578780799860532750616e-01,
	-8.694568971167362743327708e-01,
	4.019566681155577786649878e-01,
	9.6778633541687993721617774e-01,
	-6.734405869050344734943028e-01,
}

// Results for 1e5 * Pi + vf[i]
@(rodata)
sinLarge := [10]f64{
	-9.646661658548936063912e-01,
	9.933822527198506903752e-01,
	-2.7335587036246899796e-01,
	9.55862576853689321268e-01,
	-2.099421066862688873691e-01,
	2.13557878070308981163e-01,
	-8.694568970959221300497e-01,
	4.01956668098863248917e-01,
	9.67786335404528727927e-01,
	-6.7344058693131973066e-01,
}
@(rodata)
sinh := [10]f64{
	7.2661916084208532301448439e+01,
	1.1479409110035194500526446e+03,
	-2.8043136512812518927312641e-01,
	-7.499429091181587232835164e+01,
	7.6552466042906758523925934e+03,
	9.3031583421672014313789064e+00,
	9.330815755828109072810322e+01,
	7.6179893137269146407361477e+00,
	3.021769180549615819524392e+00,
	-2.95950575724449499189888e+03,
}
@(rodata)
sqrt := [10]f64{
	2.2313699659365484748756904e+00,
	2.7818829009464263511285458e+00,
	5.2619393496314796848143251e-01,
	2.2384377628763938724244104e+00,
	3.1042380236055381099288487e+00,
	1.7106657298385224403917771e+00,
	2.286718922705479046148059e+00,
	1.6516476350711159636222979e+00,
	1.3510396336454586262419247e+00,
	2.9471892997524949215723329e+00,
}
@(rodata)
tan := [10]f64{
	-3.661316565040227801781974e+00,
	8.64900232648597589369854e+00,
	-2.8417941955033612725238097e-01,
	3.253290185974728640827156e+00,
	2.147275640380293804770778e-01,
	-2.18600910711067004921551e-01,
	-1.760002817872367935518928e+00,
	-4.389808914752818126249079e-01,
	-3.843885560201130679995041e+00,
	9.10988793377685105753416e-01,
}

// Results for 1e5 * Pi + vf[i]
@(rodata)
tanLarge := [10]f64{
	-3.66131656475596512705e+00,
	8.6490023287202547927e+00,
	-2.841794195104782406e-01,
	3.2532901861033120983e+00,
	2.14727564046880001365e-01,
	-2.18600910700688062874e-01,
	-1.760002817699722747043e+00,
	-4.38980891453536115952e-01,
	-3.84388555942723509071e+00,
	9.1098879344275101051e-01,
}
@(rodata)
tanh := [10]f64{
	9.9990531206936338549262119e-01,
	9.9999962057085294197613294e-01,
	-2.7001505097318677233756845e-01,
	-9.9991110943061718603541401e-01,
	9.9999999146798465745022007e-01,
	9.9427249436125236705001048e-01,
	9.9994257600983138572705076e-01,
	9.9149409509772875982054701e-01,
	9.4936501296239685514466577e-01,
	-9.9999994291374030946055701e-01,
}

Pi :: 0h4009_21fb_5444_2d18

// arguments and expected results for special cases
@(rodata)
pow10_literals := [632]f64{
	1.0e-323, 1.0e-322, 1.0e-321, 1.0e-320, 1.0e-319, 1.0e-318, 1.0e-317, 1.0e-316,
	1.0e-315, 1.0e-314, 1.0e-313, 1.0e-312, 1.0e-311, 1.0e-310, 1.0e-309, 1.0e-308,
	1.0e-307, 1.0e-306, 1.0e-305, 1.0e-304, 1.0e-303, 1.0e-302, 1.0e-301, 1.0e-300,
	1.0e-299, 1.0e-298, 1.0e-297, 1.0e-296, 1.0e-295, 1.0e-294, 1.0e-293, 1.0e-292,
	1.0e-291, 1.0e-290, 1.0e-289, 1.0e-288, 1.0e-287, 1.0e-286, 1.0e-285, 1.0e-284,
	1.0e-283, 1.0e-282, 1.0e-281, 1.0e-280, 1.0e-279, 1.0e-278, 1.0e-277, 1.0e-276,
	1.0e-275, 1.0e-274, 1.0e-273, 1.0e-272, 1.0e-271, 1.0e-270, 1.0e-269, 1.0e-268,
	1.0e-267, 1.0e-266, 1.0e-265, 1.0e-264, 1.0e-263, 1.0e-262, 1.0e-261, 1.0e-260,
	1.0e-259, 1.0e-258, 1.0e-257, 1.0e-256, 1.0e-255, 1.0e-254, 1.0e-253, 1.0e-252,
	1.0e-251, 1.0e-250, 1.0e-249, 1.0e-248, 1.0e-247, 1.0e-246, 1.0e-245, 1.0e-244,
	1.0e-243, 1.0e-242, 1.0e-241, 1.0e-240, 1.0e-239, 1.0e-238, 1.0e-237, 1.0e-236,
	1.0e-235, 1.0e-234, 1.0e-233, 1.0e-232, 1.0e-231, 1.0e-230, 1.0e-229, 1.0e-228,
	1.0e-227, 1.0e-226, 1.0e-225, 1.0e-224, 1.0e-223, 1.0e-222, 1.0e-221, 1.0e-220,
	1.0e-219, 1.0e-218, 1.0e-217, 1.0e-216, 1.0e-215, 1.0e-214, 1.0e-213, 1.0e-212,
	1.0e-211, 1.0e-210, 1.0e-209, 1.0e-208, 1.0e-207, 1.0e-206, 1.0e-205, 1.0e-204,
	1.0e-203, 1.0e-202, 1.0e-201, 1.0e-200, 1.0e-199, 1.0e-198, 1.0e-197, 1.0e-196,
	1.0e-195, 1.0e-194, 1.0e-193, 1.0e-192, 1.0e-191, 1.0e-190, 1.0e-189, 1.0e-188,
	1.0e-187, 1.0e-186, 1.0e-185, 1.0e-184, 1.0e-183, 1.0e-182, 1.0e-181, 1.0e-180,
	1.0e-179, 1.0e-178, 1.0e-177, 1.0e-176, 1.0e-175, 1.0e-174, 1.0e-173, 1.0e-172,
	1.0e-171, 1.0e-170, 1.0e-169, 1.0e-168, 1.0e-167, 1.0e-166, 1.0e-165, 1.0e-164,
	1.0e-163, 1.0e-162, 1.0e-161, 1.0e-160, 1.0e-159, 1.0e-158, 1.0e-157, 1.0e-156,
	1.0e-155, 1.0e-154, 1.0e-153, 1.0e-152, 1.0e-151, 1.0e-150, 1.0e-149, 1.0e-148,
	1.0e-147, 1.0e-146, 1.0e-145, 1.0e-144, 1.0e-143, 1.0e-142, 1.0e-141, 1.0e-140,
	1.0e-139, 1.0e-138, 1.0e-137, 1.0e-136, 1.0e-135, 1.0e-134, 1.0e-133, 1.0e-132,
	1.0e-131, 1.0e-130, 1.0e-129, 1.0e-128, 1.0e-127, 1.0e-126, 1.0e-125, 1.0e-124,
	1.0e-123, 1.0e-122, 1.0e-121, 1.0e-120, 1.0e-119, 1.0e-118, 1.0e-117, 1.0e-116,
	1.0e-115, 1.0e-114, 1.0e-113, 1.0e-112, 1.0e-111, 1.0e-110, 1.0e-109, 1.0e-108,
	1.0e-107, 1.0e-106, 1.0e-105, 1.0e-104, 1.0e-103, 1.0e-102, 1.0e-101, 1.0e-100,
	1.0e-99, 1.0e-98, 1.0e-97, 1.0e-96, 1.0e-95, 1.0e-94, 1.0e-93, 1.0e-92,
	1.0e-91, 1.0e-90, 1.0e-89, 1.0e-88, 1.0e-87, 1.0e-86, 1.0e-85, 1.0e-84,
	1.0e-83, 1.0e-82, 1.0e-81, 1.0e-80, 1.0e-79, 1.0e-78, 1.0e-77, 1.0e-76,
	1.0e-75, 1.0e-74, 1.0e-73, 1.0e-72, 1.0e-71, 1.0e-70, 1.0e-69, 1.0e-68,
	1.0e-67, 1.0e-66, 1.0e-65, 1.0e-64, 1.0e-63, 1.0e-62, 1.0e-61, 1.0e-60,
	1.0e-59, 1.0e-58, 1.0e-57, 1.0e-56, 1.0e-55, 1.0e-54, 1.0e-53, 1.0e-52,
	1.0e-51, 1.0e-50, 1.0e-49, 1.0e-48, 1.0e-47, 1.0e-46, 1.0e-45, 1.0e-44,
	1.0e-43, 1.0e-42, 1.0e-41, 1.0e-40, 1.0e-39, 1.0e-38, 1.0e-37, 1.0e-36,
	1.0e-35, 1.0e-34, 1.0e-33, 1.0e-32, 1.0e-31, 1.0e-30, 1.0e-29, 1.0e-28,
	1.0e-27, 1.0e-26, 1.0e-25, 1.0e-24, 1.0e-23, 1.0e-22, 1.0e-21, 1.0e-20,
	1.0e-19, 1.0e-18, 1.0e-17, 1.0e-16, 1.0e-15, 1.0e-14, 1.0e-13, 1.0e-12,
	1.0e-11, 1.0e-10, 1.0e-9, 1.0e-8, 1.0e-7, 1.0e-6, 1.0e-5, 1.0e-4,
	1.0e-3, 1.0e-2, 1.0e-1, 1.0e0, 1.0e1, 1.0e2, 1.0e3, 1.0e4,
	1.0e5, 1.0e6, 1.0e7, 1.0e8, 1.0e9, 1.0e10, 1.0e11, 1.0e12,
	1.0e13, 1.0e14, 1.0e15, 1.0e16, 1.0e17, 1.0e18, 1.0e19, 1.0e20,
	1.0e21, 1.0e22, 1.0e23, 1.0e24, 1.0e25, 1.0e26, 1.0e27, 1.0e28,
	1.0e29, 1.0e30, 1.0e31, 1.0e32, 1.0e33, 1.0e34, 1.0e35, 1.0e36,
	1.0e37, 1.0e38, 1.0e39, 1.0e40, 1.0e41, 1.0e42, 1.0e43, 1.0e44,
	1.0e45, 1.0e46, 1.0e47, 1.0e48, 1.0e49, 1.0e50, 1.0e51, 1.0e52,
	1.0e53, 1.0e54, 1.0e55, 1.0e56, 1.0e57, 1.0e58, 1.0e59, 1.0e60,
	1.0e61, 1.0e62, 1.0e63, 1.0e64, 1.0e65, 1.0e66, 1.0e67, 1.0e68,
	1.0e69, 1.0e70, 1.0e71, 1.0e72, 1.0e73, 1.0e74, 1.0e75, 1.0e76,
	1.0e77, 1.0e78, 1.0e79, 1.0e80, 1.0e81, 1.0e82, 1.0e83, 1.0e84,
	1.0e85, 1.0e86, 1.0e87, 1.0e88, 1.0e89, 1.0e90, 1.0e91, 1.0e92,
	1.0e93, 1.0e94, 1.0e95, 1.0e96, 1.0e97, 1.0e98, 1.0e99, 1.0e100,
	1.0e101, 1.0e102, 1.0e103, 1.0e104, 1.0e105, 1.0e106, 1.0e107, 1.0e108,
	1.0e109, 1.0e110, 1.0e111, 1.0e112, 1.0e113, 1.0e114, 1.0e115, 1.0e116,
	1.0e117, 1.0e118, 1.0e119, 1.0e120, 1.0e121, 1.0e122, 1.0e123, 1.0e124,
	1.0e125, 1.0e126, 1.0e127, 1.0e128, 1.0e129, 1.0e130, 1.0e131, 1.0e132,
	1.0e133, 1.0e134, 1.0e135, 1.0e136, 1.0e137, 1.0e138, 1.0e139, 1.0e140,
	1.0e141, 1.0e142, 1.0e143, 1.0e144, 1.0e145, 1.0e146, 1.0e147, 1.0e148,
	1.0e149, 1.0e150, 1.0e151, 1.0e152, 1.0e153, 1.0e154, 1.0e155, 1.0e156,
	1.0e157, 1.0e158, 1.0e159, 1.0e160, 1.0e161, 1.0e162, 1.0e163, 1.0e164,
	1.0e165, 1.0e166, 1.0e167, 1.0e168, 1.0e169, 1.0e170, 1.0e171, 1.0e172,
	1.0e173, 1.0e174, 1.0e175, 1.0e176, 1.0e177, 1.0e178, 1.0e179, 1.0e180,
	1.0e181, 1.0e182, 1.0e183, 1.0e184, 1.0e185, 1.0e186, 1.0e187, 1.0e188,
	1.0e189, 1.0e190, 1.0e191, 1.0e192, 1.0e193, 1.0e194, 1.0e195, 1.0e196,
	1.0e197, 1.0e198, 1.0e199, 1.0e200, 1.0e201, 1.0e202, 1.0e203, 1.0e204,
	1.0e205, 1.0e206, 1.0e207, 1.0e208, 1.0e209, 1.0e210, 1.0e211, 1.0e212,
	1.0e213, 1.0e214, 1.0e215, 1.0e216, 1.0e217, 1.0e218, 1.0e219, 1.0e220,
	1.0e221, 1.0e222, 1.0e223, 1.0e224, 1.0e225, 1.0e226, 1.0e227, 1.0e228,
	1.0e229, 1.0e230, 1.0e231, 1.0e232, 1.0e233, 1.0e234, 1.0e235, 1.0e236,
	1.0e237, 1.0e238, 1.0e239, 1.0e240, 1.0e241, 1.0e242, 1.0e243, 1.0e244,
	1.0e245, 1.0e246, 1.0e247, 1.0e248, 1.0e249, 1.0e250, 1.0e251, 1.0e252,
	1.0e253, 1.0e254, 1.0e255, 1.0e256, 1.0e257, 1.0e258, 1.0e259, 1.0e260,
	1.0e261, 1.0e262, 1.0e263, 1.0e264, 1.0e265, 1.0e266, 1.0e267, 1.0e268,
	1.0e269, 1.0e270, 1.0e271, 1.0e272, 1.0e273, 1.0e274, 1.0e275, 1.0e276,
	1.0e277, 1.0e278, 1.0e279, 1.0e280, 1.0e281, 1.0e282, 1.0e283, 1.0e284,
	1.0e285, 1.0e286, 1.0e287, 1.0e288, 1.0e289, 1.0e290, 1.0e291, 1.0e292,
	1.0e293, 1.0e294, 1.0e295, 1.0e296, 1.0e297, 1.0e298, 1.0e299, 1.0e300,
	1.0e301, 1.0e302, 1.0e303, 1.0e304, 1.0e305, 1.0e306, 1.0e307, 1.0e308,
}

Binary_Case :: struct {
	x, y, want: f64,
}

Sincos_Case :: struct {
	x, sin, cos: f64,
	j:           u64,
	z:           f64,
}

Nextafter_f32 :: struct {
	x, y, r: f32,
}
Nextafter_f64 :: struct {
	x, y, r: f64,
}

// As in C, not Go: nextafter(x, y) returns y when x == y.
test_nextafter :: proc() -> Tally {
	t: Tally
	nextafter_f64_data := [39]Nextafter_f64{
		{0h3c00000000000000, math.f64_from_bits(0x7ff4200000000000), math.f64_from_bits(0x7ff8000000000001)}, // +1 -> +NaN = +canonical NaN
		{0h3c00000000000000, math.f64_from_bits(0xfff4200000000000), math.f64_from_bits(0x7ff8000000000001)}, // +1 -> -NaN = +canonical NaN
		{0hbc00000000000000, math.f64_from_bits(0x7ff4200000000000), math.f64_from_bits(0x7ff8000000000001)}, // -1 -> +NaN = +canonical NaN
		{0hbc00000000000000, math.f64_from_bits(0xfff4200000000000), math.f64_from_bits(0x7ff8000000000001)}, // -1 -> -NaN = +canonical NaN

		{math.f64_from_bits(0x7ff4200000000000), 0h3c00000000000000, math.f64_from_bits(0x7ff8000000000001)}, // +NaN -> +1 = +canonical NaN
		{math.f64_from_bits(0xfff4200000000000), 0h3c00000000000000, math.f64_from_bits(0x7ff8000000000001)}, // -NaN -> +1 = +canonical NaN
		{math.f64_from_bits(0x7ff4200000000000), 0hbc00000000000000, math.f64_from_bits(0x7ff8000000000001)}, // +NaN -> -1 = +canonical NaN
		{math.f64_from_bits(0xfff4200000000000), 0hbc00000000000000, math.f64_from_bits(0x7ff8000000000001)}, // -NaN -> -1 = +canonical NaN

		{0h0000000000000000, 0h8000000000000000, 0h8000000000000000}, // +0 -> -0 = -0
		{0h0000000000000000, +1, 0h0000000000000001}, // +0 -> +1 = +smallest subnormal
		{0h0000000000000000, -1, 0h8000000000000001}, // +0 -> -1 = -smallest subnormal

		{0h0000000000000000, 0h0000000000000000, 0h0000000000000000}, // +0 -> +0 = +0
		{0h0000000000000000, 0h8000000000000000, 0h8000000000000000}, // +0 -> -0 = -0
		{0h0000000000000000, +1, 0h0000000000000001}, // +0 -> +1 = +smallest subnormal
		{0h0000000000000000, -1, 0h8000000000000001}, // +0 -> -1 = -smallest subnormal

		{0h8000000000000000, 0h0000000000000000, 0h0000000000000000}, // -0 -> +0 = +0
		{0h8000000000000000, 0h8000000000000000, 0h8000000000000000}, // -0 -> -0 = -0
		{0h8000000000000000, +1, 0h0000000000000001}, // -0 -> +1 = +smallest subnormal
		{0h8000000000000000, -1, 0h8000000000000001}, // -0 -> -1 = -smallest subnormal

		{0h0000000000000001, -1, 0h0000000000000000}, // +smallest subnormal -> -1 = +0
		{0h8000000000000001, +1, 0h8000000000000000}, // -smallest subnormal -> +1 = -0

		{0h03ffffffffffffff, +1, 0h0400000000000000}, // +largest subnormal -> +1 = +smallest normal
		{0h0400000000000000, -1, 0h03ffffffffffffff}, // +smallest normal   -> -1 = +largest subnormal
		{0h83ffffffffffffff, -1, 0h8400000000000000}, // -largest subnormal -> -1 = -smallest normal
		{0h8400000000000000, +1, 0h83ffffffffffffff}, // -smallest normal   -> +1 = -largest subnormal

		{0h3ff0000000000000, 0, 0h3fefffffffffffff},  // +1 ->  0 = +1-ulp
		{0h3ff0000000000000, +1, 0h3ff0000000000000}, // +1 -> +1 = +1
		{0h3ff0000000000000, +2, 0h3ff0000000000001}, // +1 -> +2 = +1+ulp

		{0hbff0000000000000, 0, 0hbfefffffffffffff},  // -1 ->  0 = -1+ulp
		{0hbff0000000000000, -1, 0hbff0000000000000}, // -1 -> -1 = -1
		{0hbff0000000000000, -2, 0hbff0000000000001}, // -1 -> +2 = -1-ulp

		{0h3ff0000000000000, 0hfff0000000000000, 0h3fefffffffffffff}, // +1 -> -inf = +1-ulp
		{0hbff0000000000000, 0h7ff0000000000000, 0hbfefffffffffffff}, // -1 -> +inf = -1+ulp

		{0h7fefffffffffffff, 0h7ff0000000000000, 0h7ff0000000000000}, // +max -> +inf = +inf
		{0h7ff0000000000000, 0h7ff0000000000000, 0h7ff0000000000000}, // +inf -> +inf = +inf
		{0h7ff0000000000000, 0, 0h7fefffffffffffff}, // +inf -> 0 = +max

		{0hffefffffffffffff, 0hfff0000000000000, 0hfff0000000000000}, // -max -> -inf = -inf
		{0hfff0000000000000, 0hfff0000000000000, 0hfff0000000000000}, // -inf -> -inf = -inf
		{0hfff0000000000000, 0, 0hffefffffffffffff}, // -inf -> 0 = -max
	}
	nextafter_f32_data := [39]Nextafter_f32{
		{+1, math.f32_from_bits(0x7f842000), math.f32_from_bits(0x7fc00000)}, // +1 -> +NaN = +canonical NaN
		{+1, math.f32_from_bits(0xff842000), math.f32_from_bits(0x7fc00000)}, // +1 -> -NaN = +canonical NaN
		{-1, math.f32_from_bits(0x7f842000), math.f32_from_bits(0x7fc00000)}, // -1 -> +NaN = +canonical NaN
		{-1, math.f32_from_bits(0xff842000), math.f32_from_bits(0x7fc00000)}, // -1 -> -NaN = +canonical NaN

		{math.f32_from_bits(0x7f842000), +1, math.f32_from_bits(0x7fc00000)}, // +NaN -> +1 = +canonical NaN
		{math.f32_from_bits(0xff842000), +1, math.f32_from_bits(0x7fc00000)}, // -NaN -> +1 = +canonical NaN
		{math.f32_from_bits(0x7f842000), -1, math.f32_from_bits(0x7fc00000)}, // +NaN -> -1 = +canonical NaN
		{math.f32_from_bits(0xff842000), -1, math.f32_from_bits(0x7fc00000)}, // -NaN -> -1 = +canonical NaN

		{0h00000000, 0h80000000, 0h80000000}, // +0 -> -0 = -0
		{0h00000000, +1, 0h00000001},         // +0 -> +1 = +smallest subnormal
		{0h00000000, -1, 0h80000001},         // +0 -> -1 = -smallest subnormal

		{0h00000000, 0h00000000, 0h00000000}, // +0 -> +0 = +0
		{0h00000000, 0h80000000, 0h80000000}, // +0 -> -0 = -0
		{0h00000000, +1, 0h00000001},         // +0 -> +1 = +smallest subnormal
		{0h00000000, -1, 0h80000001},         // +0 -> -1 = -smallest subnormal

		{0h80000000, 0h00000000, 0h00000000}, // -0 -> +0 = +0
		{0h80000000, 0h80000000, 0h80000000}, // -0 -> -0 = -0
		{0h80000000, +1, 0h00000001},         // -0 -> +1 = +smallest subnormal
		{0h80000000, -1, 0h80000001},         // -0 -> -1 = -smallest subnormal

		{0h00000001, -1, 0h00000000}, // +smallest subnormal -> -1 = +0
		{0h80000001, +1, 0h80000000}, // -smallest subnormal -> +1 = -0

		{0h03ffffff, +1, 0h04000000}, // +largest subnormal -> +1 = +smallest normal
		{0h04000000, -1, 0h03ffffff}, // +smallest normal   -> -1 = +largest subnormal
		{0h83ffffff, -1, 0h84000000}, // -largest subnormal -> -1 = -smallest normal
		{0h84000000, +1, 0h83ffffff}, // -smallest normal   -> +1 = -largest subnormal

		{0h3f800000, 0, 0h3f7fffff},  // +1 ->  0 = +1-ulp
		{0h3f800000, +1, 0h3f800000}, // +1 -> +1 = +1
		{0h3f800000, +2, 0h3f800001}, // +1 -> +2 = +1+ulp

		{0hbf800000, 0, 0hbf7fffff},  // -1 ->  0 = -1+ulp
		{0hbf800000, -1, 0hbf800000}, // -1 -> -1 = -1
		{0hbf800000, -2, 0hbf800001}, // -1 -> +2 = -1-ulp

		{0h3c000000, 0hfc000000, 0h3bffffff}, // +1 -> -inf = +1-ulp
		{0hbc000000, 0h7c000000, 0hbbffffff}, // -1 -> +inf = -1+ulp

		{0h7bffffff, 0h7c000000, 0h7c000000}, // +max -> +inf = +inf
		{0h7c000000, 0h7c000000, 0h7c000000}, // +inf -> +inf = +inf
		{0h7c000000, 0, 0h7bffffff},          // +inf -> 0 = +max

		{0hfbffffff, 0hfc000000, 0hfc000000}, // -max -> -inf = -inf
		{0hfc000000, 0hfc000000, 0hfc000000}, // -inf -> -inf = -inf
		{0hfc000000, 0, 0hfbffffff},          // -inf -> 0 = -max
	}
	for i in 0..<len(nextafter_f32_data) {
		datum := nextafter_f32_data[i]
		r := math.nextafter_f32(datum.x, datum.y)
		expect(inout t, math.is_nan_f32(r) if math.is_nan_f32(datum.r) else math.f32_bits(r) == math.f32_bits(datum.r))
	}
	for i in 0..<len(nextafter_f64_data) {
		datum := nextafter_f64_data[i]
		r := math.nextafter_f64(datum.x, datum.y)
		expect(inout t, math.is_nan_f64(r) if math.is_nan_f64(datum.r) else math.f64_bits(r) == math.f64_bits(datum.r))
	}
	return t
}

// Upstream compares with the length of what strconv writes. Here the digits are peeled off one by one.
digit_count :: proc(n: u64, base: int) -> int {
	n, count := n, 1
	for n >= u64(base) {
		n /= u64(base)
		count += 1
	}
	return count
}

test_count_digits :: proc() -> Tally {
	t: Tally
	for base in 2..=16 {
		for n in 0..<base*base*base {
			expect(inout t, math.count_digits_of_base(i64(n), base) == digit_count(u64(n), base))
		}
	}
	bases := [?]int{2, 3, 7, 8, 10, 16, 32}
	for base in bases {
		expect(inout t, math.count_digits_of_base(min(i8), base) == digit_count(128, base))
		expect(inout t, math.count_digits_of_base(min(i16), base) == digit_count(1<<15, base))
		expect(inout t, math.count_digits_of_base(min(i32), base) == digit_count(1<<31, base))
		expect(inout t, math.count_digits_of_base(min(i64), base) == digit_count(1<<63, base))
		expect(inout t, math.count_digits_of_base(min(i64)+1, base) == digit_count(1<<63-1, base))
		expect(inout t, math.count_digits_of_base(i8(-1), base) == 1)
		expect(inout t, math.count_digits_of_base(max(i8), base) == digit_count(127, base))
		expect(inout t, math.count_digits_of_base(max(i64), base) == digit_count(1<<63-1, base))
		expect(inout t, math.count_digits_of_base(max(u8), base) == digit_count(255, base))
		expect(inout t, math.count_digits_of_base(max(u16), base) == digit_count(1<<16-1, base))
		expect(inout t, math.count_digits_of_base(max(u32), base) == digit_count(1<<32-1, base))
		expect(inout t, math.count_digits_of_base(max(u64), base) == digit_count(max(u64), base))
		expect(inout t, math.count_digits_of_base(max(u64)-1, base) == digit_count(max(u64)-1, base))
	}
	return t
}

test_classify_f32 :: proc() -> Tally {
	t: Tally
	r: math.Float_Class

	Datum :: struct {
		i: int,
		v: f32,
		e: math.Float_Class,
	}
	data := [?]Datum{
		{0, 1.2, .Normal},
		{1, 0h0000_0001, .Subnormal},
		{2, 0.0, .Zero},
		{3, -0.0, .Neg_Zero},
		{4, math.snan_f32(), .NaN},
		{5, math.qnan_f32(), .NaN},
		{6, math.INF_F32, .Inf},
		{7, math.NEG_INF_F32, .Neg_Inf},
	}

	for d in data {
		r = math.classify_f32(d.v)
		expect(inout t, r == d.e)
	}
	return t
}

test_classify_f64 :: proc() -> Tally {
	t: Tally
	r: math.Float_Class

	Datum :: struct {
		i: int,
		v: f64,
		e: math.Float_Class,
	}
	data := [?]Datum{
		{0, 1.2, .Normal},
		{1, 0h0000_0000_0000_0001, .Subnormal},
		{2, 0.0, .Zero},
		{3, -0.0, .Neg_Zero},
		{4, math.snan_f64(), .NaN},
		{5, math.qnan_f64(), .NaN},
		{6, math.INF_F64, .Inf},
		{7, math.NEG_INF_F64, .Neg_Inf},
	}

	for d in data {
		r = math.classify_f64(d.v)
		expect(inout t, r == d.e)
	}
	return t
}

test_trunc_f32 :: proc() -> Tally {
	t: Tally
	r, v: f32

	Datum :: struct {
		i: int,
		v: f32,
		e: f32,
	}
	data := [?]Datum{
		{0, 10.5, 10}, // Issue #1574 fract in linalg/glm is broken
		{1, -10.5, -10},

		{2, math.F32_MAX, math.F32_MAX},
		{3, -math.F32_MAX, -math.F32_MAX},
		{4, math.F32_MIN, 0.0},
		{5, -math.F32_MIN, -0.0},
		{6, 0.0, 0.0},
		{7, -0.0, -0.0},
		{8, 1, 1},
		{9, -1, -1},
		{10, math.INF_F32, math.INF_F32},
		{11, math.NEG_INF_F32, math.NEG_INF_F32},

		/* From https://en.wikipedia.org/wiki/Single-precision_floating-point_format */
		{12, 0h3F80_0001, 1}, // 0x1.000002p+0 (smallest > 1)
		{13, -0h3F80_0001, -1},
		{14, 0h3F7F_FFFF, 0.0}, // 0x1.fffffep-1 (largest < 1)
		{15, -0h3F7F_FFFF, -0.0},
		{16, 0h0000_0001, 0.0}, // 0x0.000002p-126 (smallest subnormal)
		{17, -0h0000_0001, -0.0},
		{18, 0h007F_FFFF, 0.0}, // 0x0.fffffep-126 (largest subnormal)
		{19, -0h007F_FFFF, -0.0},

		/* From libc-test src/math/sanity/truncf.h */
		{20, 0hC101_11D0, -8},   // -0x1.0223ap+3
		{21, 0h408B_0C34, 4},    // 0x1.161868p+2
		{22, 0hC106_1A5A, -8},   // -0x1.0c34b4p+3
		{23, 0hC0D1_0378, -6},   // -0x1.a206fp+2
		{24, 0h4114_45DE, 9},    // 0x1.288bbcp+3
		{25, 0h3F29_77E8, 0.0},  // 0x1.52efdp-1
		{26, 0hBED0_2E64, -0.0}, // -0x1.a05cc8p-2
		{27, 0h3F0F_CF7D, 0.0},  // 0x1.1f9efap-1
		{28, 0h3F46_2ED8, 0.0},  // 0x1.8c5dbp-1
		{29, 0hBF2D_C375, -0.0}, // -0x1.5b86eap-1
	}

	for d in data {
		r = math.trunc_f32(d.v)
		expect(inout t, r == d.e)
	}

	v = math.snan_f32()
	r = math.trunc_f32(v)
	expect(inout t, math.is_nan_f32(r))

	v = math.qnan_f32()
	r = math.trunc_f32(v)
	expect(inout t, math.is_nan_f32(r))
	return t
}

test_trunc_f64 :: proc() -> Tally {
	t: Tally
	r, v: f64

	Datum :: struct {
		i: int,
		v: f64,
		e: f64,
	}
	data := [?]Datum{
		{0, 10.5, 10}, // Issue #1574 fract in linalg/glm is broken
		{1, -10.5, -10},

		{2, math.F64_MAX, math.F64_MAX},
		{3, -math.F64_MAX, -math.F64_MAX},
		{4, math.F64_MIN, 0.0},
		{5, -math.F64_MIN, -0.0},
		{6, 0.0, 0.0},
		{7, -0.0, -0.0},
		{8, 1, 1},
		{9, -1, -1},
		{10, math.INF_F64, math.INF_F64},
		{11, math.NEG_INF_F64, math.NEG_INF_F64},

		/* From https://en.wikipedia.org/wiki/Double-precision_floating-point_format */
		{12, 0h3FF0_0000_0000_0001, 1}, // 0x1.0000000000001p+0 (smallest > 1)
		{13, -0h3FF0_0000_0000_0001, -1},
		{14, 0h3FEF_FFFF_FFFF_FFFF, 0.0}, // 0x1.fffffffffffffp-1 (largest < 1)
		{15, -0h3FEF_FFFF_FFFF_FFFF, -0.0},
		{16, 0h0000_0000_0000_0001, 0.0}, // 0x0.0000000000001p-1022 (smallest subnormal)
		{17, -0h0000_0000_0000_0001, -0.0},
		{18, 0h000F_FFFF_FFFF_FFFF, 0.0}, // 0x0.fffffffffffffp-1022 (largest subnormal)
		{19, -0h000F_FFFF_FFFF_FFFF, -0.0},

		/* From libc-test src/math/sanity/trunc.h */
		{20, 0hC020_2239_F3C6_A8F1, -8},   // -0x1.02239f3c6a8f1p+3
		{21, 0h4011_6186_8E18_BC67, 4},    // 0x1.161868e18bc67p+2
		{22, 0hC020_C34B_3E01_E6E7, -8},   // -0x1.0c34b3e01e6e7p+3
		{23, 0hC01A_206F_0A19_DCC4, -6},   // -0x1.a206f0a19dcc4p+2
		{24, 0h4022_88BB_B0D6_A1E6, 9},    // 0x1.288bbb0d6a1e6p+3
		{25, 0h3FE5_2EFD_0CD8_0497, 0.0},  // 0x1.52efd0cd80497p-1
		{26, 0hBFDA_05CC_7544_81D1, -0.0}, // -0x1.a05cc754481d1p-2
		{27, 0h3FE1_F9EF_9347_45CB, 0.0},  // 0x1.1f9ef934745cbp-1
		{28, 0h3FE8_C5DB_097F_7442, 0.0},  // 0x1.8c5db097f7442p-1
		{29, 0hBFE5_B86E_A811_8A0E, -0.0}, // -0x1.5b86ea8118a0ep-1
	}

	for d in data {
		r = math.trunc_f64(d.v)
		expect(inout t, r == d.e)
	}

	v = math.snan_f64()
	r = math.trunc_f64(v)
	expect(inout t, math.is_nan_f64(r))

	v = math.qnan_f64()
	r = math.trunc_f64(v)
	expect(inout t, math.is_nan_f64(r))
	return t
}

test_round_f32 :: proc() -> Tally {
	t: Tally
	r, v: f32

	Datum :: struct {
		i: int,
		v: f32,
		e: f32,
	}
	data := [?]Datum{
		{0, 10.5, 11},
		{1, -10.5, -11},

		{2, math.F32_MAX, math.F32_MAX},
		{3, -math.F32_MAX, -math.F32_MAX},
		{4, math.F32_MIN, 0.0},
		{5, -math.F32_MIN, -0.0},
		{6, 0.0, 0.0},
		{7, -0.0, -0.0},
		{8, 1, 1},
		{9, -1, -1},
		{10, math.INF_F32, math.INF_F32},
		{11, math.NEG_INF_F32, math.NEG_INF_F32},

		/* From https://en.wikipedia.org/wiki/Single-precision_floating-point_format */
		{12, 0h3F80_0001, 1}, // 0x1.000002p+0 (smallest > 1)
		{13, -0h3F80_0001, -1},
		{14, 0h3F7F_FFFF, 1}, // 0x1.fffffep-1 (largest < 1)
		{15, -0h3F7F_FFFF, -1},
		{16, 0h0000_0001, 0.0}, // 0x0.000002p-126 (smallest subnormal)
		{17, -0h0000_0001, -0.0},
		{18, 0h007F_FFFF, 0.0}, // 0x0.fffffep-126 (largest subnormal)
		{19, -0h007F_FFFF, -0.0},

		/* From libc-test src/math/sanity/roundf.h */
		{20, 0hC101_11D0, -8},   // -0x1.0223ap+3
		{21, 0h408B_0C34, 4},    // 0x1.161868p+2
		{22, 0hC106_1A5A, -8},   // -0x1.0c34b4p+3
		{23, 0hC0D1_0378, -7},   // -0x1.a206fp+2
		{24, 0h4114_45DE, 9},    // 0x1.288bbcp+3
		{25, 0h3F29_77E8, 1.0},  // 0x1.52efdp-1
		{26, 0hBED0_2E64, -0.0}, // -0x1.a05cc8p-2
		{27, 0h3F0F_CF7D, 1.0},  // 0x1.1f9efap-1
		{28, 0h3F46_2ED8, 1.0},  // 0x1.8c5dbp-1
		{29, 0hBF2D_C375, -1.0}, // -0x1.5b86eap-1
	}

	for d in data {
		r = math.round_f32(d.v)
		expect(inout t, r == d.e)
	}

	v = math.snan_f32()
	r = math.round_f32(v)
	expect(inout t, math.is_nan_f32(r))

	v = math.qnan_f32()
	r = math.round_f32(v)
	expect(inout t, math.is_nan_f32(r))
	return t
}

test_round_f64 :: proc() -> Tally {
	t: Tally
	r, v: f64

	Datum :: struct {
		i: int,
		v: f64,
		e: f64,
	}
	data := [?]Datum{
		{0, 10.5, 11}, // Issue #1574 fract in linalg/glm is broken
		{1, -10.5, -11},

		{2, math.F64_MAX, math.F64_MAX},
		{3, -math.F64_MAX, -math.F64_MAX},
		{4, math.F64_MIN, 0.0},
		{5, -math.F64_MIN, -0.0},
		{6, 0.0, 0.0},
		{7, -0.0, -0.0},
		{8, 1, 1},
		{9, -1, -1},
		{10, math.INF_F64, math.INF_F64},
		{11, math.NEG_INF_F64, math.NEG_INF_F64},

		/* From https://en.wikipedia.org/wiki/Double-precision_floating-point_format */
		{12, 0h3FF0_0000_0000_0001, 1}, // 0x1.0000000000001p+0 (smallest > 1)
		{13, -0h3FF0_0000_0000_0001, -1},
		{14, 0h3FEF_FFFF_FFFF_FFFF, 1}, // 0x1.fffffffffffffp-1 (largest < 1)
		{15, -0h3FEF_FFFF_FFFF_FFFF, -1},
		{16, 0h0000_0000_0000_0001, 0.0}, // 0x0.0000000000001p-1022 (smallest subnormal)
		{17, -0h0000_0000_0000_0001, -0.0},
		{18, 0h000F_FFFF_FFFF_FFFF, 0.0}, // 0x0.fffffffffffffp-1022 (largest subnormal)
		{19, -0h000F_FFFF_FFFF_FFFF, -0.0},

		/* From libc-test src/math/sanity/round.h */
		{20, 0hC020_2239_F3C6_A8F1, -8},   // -0x1.02239f3c6a8f1p+3
		{21, 0h4011_6186_8E18_BC67, 4},    // 0x1.161868e18bc67p+2
		{22, 0hC020_C34B_3E01_E6E7, -8},   // -0x1.0c34b3e01e6e7p+3
		{23, 0hC01A_206F_0A19_DCC4, -7},   // -0x1.a206f0a19dcc4p+2
		{24, 0h4022_88BB_B0D6_A1E6, 9},    // 0x1.288bbb0d6a1e6p+3
		{25, 0h3FE5_2EFD_0CD8_0497, 1.0},  // 0x1.52efd0cd80497p-1
		{26, 0hBFDA_05CC_7544_81D1, -0.0}, // -0x1.a05cc754481d1p-2
		{27, 0h3FE1_F9EF_9347_45CB, 1.0},  // 0x1.1f9ef934745cbp-1
		{28, 0h3FE8_C5DB_097F_7442, 1.0},  // 0x1.8c5db097f7442p-1
		{29, 0hBFE5_B86E_A811_8A0E, -1.0}, // -0x1.5b86ea8118a0ep-1
	}

	for d in data {
		r = math.round_f64(d.v)
		expect(inout t, r == d.e)
	}

	v = math.snan_f64()
	r = math.round_f64(v)
	expect(inout t, math.is_nan_f64(r))

	v = math.qnan_f64()
	r = math.round_f64(v)
	expect(inout t, math.is_nan_f64(r))
	return t
}

test_nan32 :: proc() -> Tally {
	t: Tally
	float32 := f32(math.qnan_f64())
	expect(inout t, !(float32 == float32))
	return t
}

test_nan64 :: proc() -> Tally {
	t: Tally
	float64 := math.qnan_f64()
	expect(inout t, !(float64 == float64))
	return t
}

test_acos :: proc() -> Tally {
	t: Tally
	acos_sc := [4]f64{
		math.qnan_f64(),
		0,
		math.qnan_f64(),
		math.qnan_f64(),
	}
	vfacos_sc := [4]f64{
		-Pi,
		1,
		Pi,
		math.qnan_f64(),
	}
	for i in 0..<len(vf) {
		a := vf[i] / 10
		f := math.acos_f64(a)
		expect(inout t, close(acos[i], f))
	}
	for i in 0..<len(vfacos_sc) {
		f := math.acos_f64(vfacos_sc[i])
		expect(inout t, alike(acos_sc[i], f))
	}
	return t
}

test_acosh :: proc() -> Tally {
	t: Tally
	acosh_sc := [5]f64{
		math.qnan_f64(),
		math.qnan_f64(),
		0,
		math.INF_F64,
		math.qnan_f64(),
	}
	vfacosh_sc := [5]f64{
		math.NEG_INF_F64,
		0.5,
		1,
		math.INF_F64,
		math.qnan_f64(),
	}
	for i in 0..<len(vf) {
		a := 1 + abs(vf[i])
		f := math.acosh(a)
		expect(inout t, veryclose(acosh[i], f))
	}
	for i in 0..<len(vfacosh_sc) {
		f := math.acosh(vfacosh_sc[i])
		expect(inout t, alike(acosh_sc[i], f))
	}
	return t
}

test_asin :: proc() -> Tally {
	t: Tally
	asin_sc := [5]f64{
		math.qnan_f64(),
		-0.0,
		0,
		math.qnan_f64(),
		math.qnan_f64(),
	}
	vfasin_sc := [5]f64{
		-Pi,
		-0.0,
		0,
		Pi,
		math.qnan_f64(),
	}
	for i in 0..<len(vf) {
		a := vf[i] / 10
		f := math.asin_f64(a)
		expect(inout t, veryclose(asin[i], f))
	}
	for i in 0..<len(vfasin_sc) {
		f := math.asin_f64(vfasin_sc[i])
		expect(inout t, alike(asin_sc[i], f))
	}
	return t
}

test_asinh :: proc() -> Tally {
	t: Tally
	asinh_sc := [5]f64{
		math.NEG_INF_F64,
		-0.0,
		0,
		math.INF_F64,
		math.qnan_f64(),
	}
	vfasinh_sc := [5]f64{
		math.NEG_INF_F64,
		-0.0,
		0,
		math.INF_F64,
		math.qnan_f64(),
	}
	for i in 0..<len(vf) {
		f := math.asinh(vf[i])
		expect(inout t, veryclose(asinh[i], f))
	}
	for i in 0..<len(vfasinh_sc) {
		f := math.asinh(vfasinh_sc[i])
		expect(inout t, alike(asinh_sc[i], f))
	}
	return t
}

test_atan :: proc() -> Tally {
	t: Tally
	atan_sc := [5]f64{
		-Pi/2,
		-0.0,
		0,
		Pi/2,
		math.qnan_f64(),
	}
	vfatan_sc := [5]f64{
		math.NEG_INF_F64,
		-0.0,
		0,
		math.INF_F64,
		math.qnan_f64(),
	}
	for i in 0..<len(vf) {
		f := math.atan(vf[i])
		expect(inout t, veryclose(atan[i], f))
	}
	for i in 0..<len(vfatan_sc) {
		f := math.atan(vfatan_sc[i])
		expect(inout t, alike(atan_sc[i], f))
	}
	return t
}

test_atanh :: proc() -> Tally {
	t: Tally
	atanh_sc := [9]f64{
		math.qnan_f64(),
		math.qnan_f64(),
		math.NEG_INF_F64,
		-0.0,
		0,
		math.INF_F64,
		math.qnan_f64(),
		math.qnan_f64(),
		math.qnan_f64(),
	}
	vfatanh_sc := [9]f64{
		math.NEG_INF_F64,
		-Pi,
		-1,
		-0.0,
		0,
		1,
		Pi,
		math.INF_F64,
		math.qnan_f64(),
	}
	for i in 0..<len(vf) {
		a := vf[i] / 10
		f := math.atanh(a)
		expect(inout t, veryclose(atanh[i], f))
	}
	for i in 0..<len(vfatanh_sc) {
		f := math.atanh(vfatanh_sc[i])
		expect(inout t, alike(atanh_sc[i], f))
	}
	return t
}

test_atan2 :: proc() -> Tally {
	t: Tally
	atan2_sc := [37]f64{
		-3*Pi/4,         // atan2(-Inf, -Inf)
		-Pi/2,           // atan2(-Inf, -Pi)
		-Pi/2,           // atan2(-Inf, +0)
		-Pi/2,           // atan2(-Inf, Pi)
		-Pi/4,           // atan2(-Inf, +Inf)
		math.qnan_f64(), // atan2(-Inf, NaN)
		-Pi,             // atan2(-Pi, -Inf)
		-Pi/2,           // atan2(-Pi, +0)
		-0.0,            // atan2(-Pi, Inf)
		math.qnan_f64(), // atan2(-Pi, NaN)
		-Pi,             // atan2(-0, -Inf)
		-Pi,             // atan2(-0, -Pi)
		-Pi,             // atan2(-0, -0)
		-0.0,            // atan2(-0, +0)
		-0.0,            // atan2(-0, Pi)
		-0.0,            // atan2(-0, +Inf)
		math.qnan_f64(), // atan2(-0, NaN)
		Pi, // atan2(+0, -Inf)
		Pi, // atan2(+0, -Pi)
		Pi, // atan2(+0, -0)
		0,  // atan2(+0, +0)
		0,  // atan2(+0, Pi)
		0,  // atan2(+0, +Inf)
		math.qnan_f64(), // atan2(+0, NaN)
		Pi,              // atan2(Pi, -Inf)
		Pi/2,            // atan2(Pi, +0)
		0,               // atan2(Pi, +Inf)
		0,               // atan2(+1, +Inf)
		-0.0,            // atan2(-1, +Inf)
		math.qnan_f64(), // atan2(Pi, NaN)
		3*Pi/4,          // atan2(+Inf, -Inf)
		Pi/2,            // atan2(+Inf, -Pi)
		Pi/2,            // atan2(+Inf, +0)
		Pi/2,            // atan2(+Inf, Pi)
		Pi/4,            // atan2(+Inf, +Inf)
		math.qnan_f64(), // atan2(+Inf, NaN)
		math.qnan_f64(), // atan2(NaN, NaN)
	}
	vfatan2_sc := [37][2]f64{
		{math.NEG_INF_F64, math.NEG_INF_F64},
		{math.NEG_INF_F64, -Pi},
		{math.NEG_INF_F64, 0},
		{math.NEG_INF_F64, Pi},
		{math.NEG_INF_F64, math.INF_F64},
		{math.NEG_INF_F64, math.qnan_f64()},
		{-Pi, math.NEG_INF_F64},
		{-Pi, 0},
		{-Pi, math.INF_F64},
		{-Pi, math.qnan_f64()},
		{-0.0, math.NEG_INF_F64},
		{-0.0, -Pi},
		{-0.0, -0.0},
		{-0.0, 0},
		{-0.0, Pi},
		{-0.0, math.INF_F64},
		{-0.0, math.qnan_f64()},
		{0, math.NEG_INF_F64},
		{0, -Pi},
		{0, -0.0},
		{0, 0},
		{0, Pi},
		{0, math.INF_F64},
		{0, math.qnan_f64()},
		{Pi, math.NEG_INF_F64},
		{Pi, 0},
		{Pi, math.INF_F64},
		{1.0, math.INF_F64},
		{-1.0, math.INF_F64},
		{Pi, math.qnan_f64()},
		{math.INF_F64, math.NEG_INF_F64},
		{math.INF_F64, -Pi},
		{math.INF_F64, 0},
		{math.INF_F64, Pi},
		{math.INF_F64, math.INF_F64},
		{math.INF_F64, math.qnan_f64()},
		{math.qnan_f64(), math.qnan_f64()},
	}
	for i in 0..<len(vf) {
		f := math.atan2_f64(10, vf[i])
		expect(inout t, veryclose(atan2[i], f))
	}
	for i in 0..<len(vfatan2_sc) {
		f := math.atan2_f64(vfatan2_sc[i][0], vfatan2_sc[i][1])
		expect(inout t, alike(atan2_sc[i], f))
	}
	return t
}

test_cos :: proc() -> Tally {
	t: Tally
	cos_sc := [3]f64{
		math.qnan_f64(),
		math.qnan_f64(),
		math.qnan_f64(),
	}
	vfcos_sc := [3]f64{
		math.NEG_INF_F64,
		math.INF_F64,
		math.qnan_f64(),
	}
	for i in 0..<len(vf) {
		f := math.cos_f64(vf[i])
		expect(inout t, veryclose(cos[i], f))
	}
	for i in 0..<len(vfcos_sc) {
		f := math.cos_f64(vfcos_sc[i])
		expect(inout t, alike(cos_sc[i], f))
	}
	return t
}

test_cosh :: proc() -> Tally {
	t: Tally
	cosh_sc := [5]f64{
		math.INF_F64,
		1,
		1,
		math.INF_F64,
		math.qnan_f64(),
	}
	vfcosh_sc := [5]f64{
		math.NEG_INF_F64,
		-0.0,
		0,
		math.INF_F64,
		math.qnan_f64(),
	}
	for i in 0..<len(vf) {
		f := math.cosh(vf[i])
		expect(inout t, close(cosh[i], f))
	}
	for i in 0..<len(vfcosh_sc) {
		f := math.cosh(vfcosh_sc[i])
		expect(inout t, alike(cosh_sc[i], f))
	}
	return t
}

test_sin :: proc() -> Tally {
	t: Tally
	sin_sc := [5]f64{
		math.qnan_f64(),
		-0.0,
		0,
		math.qnan_f64(),
		math.qnan_f64(),
	}
	vfsin_sc := [5]f64{
		math.NEG_INF_F64,
		-0.0,
		0,
		math.INF_F64,
		math.qnan_f64(),
	}
	for i in 0..<len(vf) {
		f := math.sin_f64(vf[i])
		expect(inout t, veryclose(sin[i], f))
	}
	for i in 0..<len(vfsin_sc) {
		f := math.sin_f64(vfsin_sc[i])
		expect(inout t, alike(sin_sc[i], f))
	}
	return t
}

test_sinh :: proc() -> Tally {
	t: Tally
	sinh_sc := [5]f64{
		math.NEG_INF_F64,
		-0.0,
		0,
		math.INF_F64,
		math.qnan_f64(),
	}
	vfsinh_sc := [5]f64{
		math.NEG_INF_F64,
		-0.0,
		0,
		math.INF_F64,
		math.qnan_f64(),
	}
	for i in 0..<len(vf) {
		f := math.sinh(vf[i])
		expect(inout t, close(sinh[i], f))
	}
	for i in 0..<len(vfsinh_sc) {
		f := math.sinh(vfsinh_sc[i])
		expect(inout t, alike(sinh_sc[i], f))
	}
	return t
}

test_sqrt :: proc() -> Tally {
	t: Tally
	for i in 0..<len(vf) {
		a := abs(vf[i])
		f := math.sqrt_f64(a)
		expect(inout t, veryclose(sqrt[i], f))
	}
	return t
}

test_tan :: proc() -> Tally {
	t: Tally
	sin_sc := [5]f64{
		math.qnan_f64(),
		-0.0,
		0,
		math.qnan_f64(),
		math.qnan_f64(),
	}
	vfsin_sc := [5]f64{
		math.NEG_INF_F64,
		-0.0,
		0,
		math.INF_F64,
		math.qnan_f64(),
	}
	for i in 0..<len(vf) {
		f := math.tan_f64(vf[i])
		expect(inout t, veryclose(tan[i], f))
	}
	// same special cases as Sin
	for i in 0..<len(vfsin_sc) {
		f := math.tan_f64(vfsin_sc[i])
		expect(inout t, alike(sin_sc[i], f))
	}
	return t
}

test_tanh :: proc() -> Tally {
	t: Tally
	tanh_sc := [5]f64{
		-1,
		-0.0,
		0,
		1,
		math.qnan_f64(),
	}
	vftanh_sc := [5]f64{
		math.NEG_INF_F64,
		-0.0,
		0,
		math.INF_F64,
		math.qnan_f64(),
	}
	for i in 0..<len(vf) {
		f := math.tanh(vf[i])
		expect(inout t, veryclose(tanh[i], f))
	}
	for i in 0..<len(vftanh_sc) {
		f := math.tanh(vftanh_sc[i])
		expect(inout t, alike(tanh_sc[i], f))
	}
	return t
}

test_large_cos :: proc() -> Tally {
	t: Tally
	large := f64(0h41132cbd0fba43a8) // 1e5 * Pi, rounded once
	for i in 0..<len(vf) {
		f1 := cosLarge[i]
		f2 := math.cos_f64(vf[i] + large)
		expect(inout t, close(f1, f2))
	}
	return t
}

test_large_sin :: proc() -> Tally {
	t: Tally
	large := f64(0h41132cbd0fba43a8) // 1e5 * Pi, rounded once
	for i in 0..<len(vf) {
		f1 := sinLarge[i]
		f2 := math.sin_f64(vf[i] + large)
		expect(inout t, close(f1, f2))
	}
	return t
}

test_large_tan :: proc() -> Tally {
	t: Tally
	large := f64(0h41132cbd0fba43a8) // 1e5 * Pi, rounded once
	for i in 0..<len(vf) {
		f1 := tanLarge[i]
		f2 := math.tan_f64(vf[i] + large)
		expect(inout t, close(f1, f2))
	}
	return t
}

test_floor_divmod :: proc() -> Tally {
	t: Tally
	for x in -50..=50 {
		for y in -9..=9 {
			if y == 0 {
				continue
			}
			want_div := int(math.floor_f64(f64(x) / f64(y)))
			want_mod := x - want_div*y

			div, mod := math.floor_divmod(x, y)
			expect(inout t, div == want_div && mod == want_mod)
			expect(inout t, math.floor_div(x, y) == want_div)
			expect(inout t, math.floor_mod(x, y) == want_mod)

			div8, mod8 := math.floor_divmod(i8(x), i8(y))
			expect(inout t, int(div8) == want_div && int(mod8) == want_mod)
		}
	}
	return t
}

test_remap :: proc() -> Tally {
	t: Tally
	expect(inout t, math.remap(f64(5.0), f64(5.0), f64(5.0), f64(10.0), f64(20.0)) == 15.0)
	expect(inout t, math.remap(f32(5), f32(5), f32(5), f32(-20), f32(-10)) == -15)
	expect(inout t, math.remap_integer(int(5), int(5), int(5), int(100), int(200)) == 150)
	expect(inout t, math.remap_integer(i8(-3), i8(-3), i8(-3), i8(-50), i8(50)) == 0)
	expect(inout t, math.remap_clamped(f64(5.0), f64(5.0), f64(5.0), f64(10.0), f64(20.0)) == 15.0)

	expect(inout t, math.remap(f64(2.5), f64(0.0), f64(10.0), f64(100.0), f64(200.0)) == 125.0)
	expect(inout t, math.remap_integer(int(25), int(0), int(100), int(100), int(200)) == 125)
	return t
}

test_bias_gain :: proc() -> Tally {
	t: Tally
	expect(inout t, math.bias(f64(0.5), f64(0.5)) == 0.5)
	expect(inout t, math.bias(f32(0.5), f32(0.25)) == 0.25)
	expect(inout t, math.bias(f64(1), f64(0.75)) == 1)
	expect(inout t, abs(math.bias(f64(0.5), f64(0.75))-0.75) < 1e-15)

	expect(inout t, math.gain(f64(0.5), f64(0.25)) == 0.5)
	expect(inout t, math.gain(f32(0.25), f32(0.25)) == 0.125)
	return t
}

test_modf :: proc() -> Tally {
	t: Tally
	Datum :: struct {
		x, i, f: f64,
	}
	data := [?]Datum{
		{0h7ff0_0000_0000_0000, 0h7ff0_0000_0000_0000, 0h0000_0000_0000_0000},
		{0hfff0_0000_0000_0000, 0hfff0_0000_0000_0000, 0h8000_0000_0000_0000},
		{0h0000_0000_0000_0000, 0h0000_0000_0000_0000, 0h0000_0000_0000_0000},
		{0h8000_0000_0000_0000, 0h8000_0000_0000_0000, 0h8000_0000_0000_0000},
		{1.5, 1, 0.5},
		{-1.5, -1, -0.5},
		{0.25, 0, 0.25},
		{-0.25, -0.0, -0.25},
		{3, 3, 0},
		{-3, -3, -0.0},
		{100.75, 100, 0.75},
	}

	for d in data {
		i, f := math.modf_f64(d.x)
		expect(inout t, math.f64_bits(i) == math.f64_bits(d.i) && math.f64_bits(f) == math.f64_bits(d.f))

		fi, ff := math.modf_f32(f32(d.x))
		expect(inout t, math.f32_bits(fi) == math.f32_bits(f32(d.i)) && math.f32_bits(ff) == math.f32_bits(f32(d.f)))
	}

	ni, nf := math.modf_f64(math.nan_f64())
	expect(inout t, math.is_nan_f64(ni) && math.is_nan_f64(nf))
	ni32, nf32 := math.modf_f32(math.nan_f32())
	expect(inout t, math.is_nan_f32(ni32) && math.is_nan_f32(nf32))
	return t
}

test_pow10 :: proc() -> Tally {
	t: Tally
	for n in ([]f64{-7.5, -2.25, -0.5, 0.5, 1.5, 2.5, 3.75}) {
		d := math.pow10_f64(n)
		expect(inout t, d == math.pow_f64(f64(10), n))
		f := math.pow10_f32(f32(n))
		expect(inout t, f == math.pow_f32(f32(10), f32(n)))
	}

	p := math.pow10_f64(f64(2.5))
	expect(inout t, p > 316.2277 && p < 316.2278)

	expect(inout t, math.pow10_f64(f64(0)) == 1)
	expect(inout t, math.pow10_f64(f64(2)) == 100)
	expect(inout t, math.pow10_f64(f64(-1)) == 0.1)
	expect(inout t, math.pow10_f32(f32(3)) == 1000)

	expect(inout t, math.pow10_f64(f64(309)) == math.inf_f64(1))
	expect(inout t, math.pow10_f64(f64(-400)) == 0)
	expect(inout t, math.pow10_f64(math.inf_f64(1)) == math.inf_f64(1))
	expect(inout t, math.pow10_f64(math.inf_f64(-1)) == 0)
	expect(inout t, math.pow10_f32(math.inf_f32(1)) == math.inf_f32(1))

	expect(inout t, math.is_nan_f64(math.pow10_f64(math.nan_f64())))
	expect(inout t, math.is_nan_f32(math.pow10_f32(math.nan_f32())))
	return t
}

test_floor_ceil :: proc() -> Tally {
	t: Tally
	Case :: struct {
		x, floor, ceil: f64,
	}
	cases := [?]Case{
		{0, 0, 0},
		{-0.0, -0.0, -0.0},
		{0.5, 0, 1},
		{-0.5, -1, -0.0},
		{1, 1, 1},
		{-1, -1, -1},
		{2.5, 2, 3},
		{-2.5, -3, -2},
		{1e-300, 0, 1},
		{-1e-300, -1, -0.0},
		{4503599627370495.5, 4503599627370495, 4503599627370496},
		{-4503599627370495.5, -4503599627370496, -4503599627370495},
		{1e300, 1e300, 1e300},
		{math.INF_F64, math.INF_F64, math.INF_F64},
		{math.NEG_INF_F64, math.NEG_INF_F64, math.NEG_INF_F64},
		{math.qnan_f64(), math.qnan_f64(), math.qnan_f64()},
	}
	for c in cases {
		f := math.floor_f64(c.x)
		expect(inout t, same_f64(f, c.floor))
		g := math.ceil_f64(c.x)
		expect(inout t, same_f64(g, c.ceil))
	}

	narrow := [?]Case{
		{0, 0, 0},
		{-0.0, -0.0, -0.0},
		{0.5, 0, 1},
		{-0.5, -1, -0.0},
		{-2.5, -3, -2},
		{511.75, 511, 512},
		{math.INF_F64, math.INF_F64, math.INF_F64},
		{math.NEG_INF_F64, math.NEG_INF_F64, math.NEG_INF_F64},
	}
	for c in narrow {
		f32f, f32c := math.floor_f32(f32(c.x)), math.ceil_f32(f32(c.x))
		expect(inout t, same_f32(f32f, f32(c.floor)) && same_f32(f32c, f32(c.ceil)))
	}
	expect(inout t, math.is_nan_f32(math.floor_f32(math.qnan_f32())) && math.is_nan_f32(math.ceil_f32(math.qnan_f32())))
	return t
}

test_copy_sign_sign_bit :: proc() -> Tally {
	t: Tally
	expect(inout t, same_f64(math.copy_sign_f64(f64(3), -1), f64(-3)))
	expect(inout t, same_f64(math.copy_sign_f64(f64(-3), 1), f64(3)))
	expect(inout t, same_f64(math.copy_sign_f64(f64(0), -1), f64(-0.0)))
	expect(inout t, same_f64(math.copy_sign_f64(f64(-0.0), 0), f64(0)))
	expect(inout t, same_f64(math.copy_sign_f64(math.INF_F64, -0.0), math.NEG_INF_F64))
	expect(inout t, same_f64(math.copy_sign_f64(f64(2), math.NEG_INF_F64), f64(-2)))
	expect(inout t, same_f64(math.copy_sign_f64(f64(2), -math.qnan_f64()), f64(-2)))
	neg_nan := math.copy_sign_f64(math.qnan_f64(), -1)
	expect(inout t, math.is_nan_f64(neg_nan) && math.sign_bit_f64(neg_nan))
	expect(inout t, same_f32(math.copy_sign_f32(f32(3), -1), f32(-3)))
	expect(inout t, same_f32(math.copy_sign_f32(f32(-0.0), 1), f32(0)))

	expect(inout t, !math.sign_bit_f64(f64(0)))
	expect(inout t, math.sign_bit_f64(f64(-0.0)))
	expect(inout t, math.sign_bit_f64(f64(-5e-324)))
	expect(inout t, !math.sign_bit_f64(math.INF_F64))
	expect(inout t, math.sign_bit_f64(math.NEG_INF_F64))
	expect(inout t, !math.sign_bit_f32(f32(0)))
	expect(inout t, math.sign_bit_f32(f32(-0.0)))
	expect(inout t, !math.sign_bit_f32(f32(1.401298464324817e-45)))
	return t
}

test_is_nan_is_inf :: proc() -> Tally {
	t: Tally
	expect(inout t, math.is_nan_f64(math.qnan_f64()))
	expect(inout t, math.is_nan_f64(math.snan_f64()))
	expect(inout t, math.is_nan_f64(math.copy_sign_f64(math.qnan_f64(), -1)))
	expect(inout t, !math.is_nan_f64(math.INF_F64))
	expect(inout t, !math.is_nan_f64(f64(math.F64_MAX)))
	expect(inout t, !math.is_nan_f64(f64(-0.0)))
	expect(inout t, math.is_nan_f32(math.qnan_f32()))
	expect(inout t, !math.is_nan_f32(math.INF_F32))

	expect(inout t, math.is_inf_f64(math.INF_F64))
	expect(inout t, math.is_inf_f64(math.NEG_INF_F64))
	expect(inout t, math.is_inf_f64(math.INF_F64, 1))
	expect(inout t, !math.is_inf_f64(math.INF_F64, -1))
	expect(inout t, math.is_inf_f64(math.NEG_INF_F64, -1))
	expect(inout t, !math.is_inf_f64(math.NEG_INF_F64, 1))
	expect(inout t, !math.is_inf_f64(math.qnan_f64()))
	expect(inout t, !math.is_inf_f64(f64(math.F64_MAX)))
	expect(inout t, !math.is_inf_f64(f64(0)))
	expect(inout t, math.is_inf_f32(math.INF_F32, 1))
	expect(inout t, !math.is_inf_f32(math.INF_F32, -1))
	expect(inout t, math.is_inf_f32(math.NEG_INF_F32, -1))
	expect(inout t, !math.is_inf_f32(math.qnan_f32()))
	return t
}

test_ilogb_logb :: proc() -> Tally {
	t: Tally
	Case :: struct {
		x:    f64,
		want: int,
	}
	cases := [?]Case{
		{1, 0},
		{-1, 0},
		{0.75, -1},
		{-8, 3},
		{1023.9, 9},
		{math.F64_MAX, 1023},
		{math.F64_MIN, -1022},
		{2.2250738585072009e-308, -1023},
		{5e-324, -1074},
		{-5e-324, -1074},
	}
	for c in cases {
		i := math.ilogb_f64(c.x)
		expect(inout t, i == c.want)
		l := math.logb_f64(c.x)
		expect(inout t, same_f64(l, f64(c.want)))
	}
	expect(inout t, math.ilogb_f64(f64(0)) == int(min(i32)))
	expect(inout t, math.ilogb_f64(f64(-0.0)) == int(min(i32)))
	expect(inout t, math.ilogb_f64(math.INF_F64) == int(max(i32)))
	expect(inout t, math.ilogb_f64(math.NEG_INF_F64) == int(max(i32)))
	expect(inout t, math.ilogb_f64(math.qnan_f64()) == int(max(i32)))
	expect(inout t, same_f64(math.logb_f64(f64(0)), math.NEG_INF_F64))
	expect(inout t, same_f64(math.logb_f64(f64(-0.0)), math.NEG_INF_F64))
	expect(inout t, same_f64(math.logb_f64(math.NEG_INF_F64), math.INF_F64))
	expect(inout t, math.is_nan_f64(math.logb_f64(math.qnan_f64())))

	expect(inout t, math.ilogb_f32(f32(0.75)) == -1)
	expect(inout t, math.ilogb_f32(f32(3.4028234663852886e38)) == 127)
	expect(inout t, math.ilogb_f32(f32(1.401298464324817e-45)) == -149)
	expect(inout t, math.ilogb_f32(f32(0)) == int(min(i32)))
	expect(inout t, same_f32(math.logb_f32(f32(-8)), f32(3)))
	expect(inout t, same_f32(math.logb_f32(f32(0)), math.NEG_INF_F32))
	return t
}

test_normalize :: proc() -> Tally {
	t: Tally
	y, e := math.normalize_f64(f64(5e-324))
	expect(inout t, same_f64(y, f64(math.F64_MIN)) && e == -52)
	y, e = math.normalize_f64(f64(-2.2250738585072009e-308))
	expect(inout t, same_f64(y, f64(-1.0020841800044862e-292)) && e == -52)
	y, e = math.normalize_f64(f64(math.F64_MIN))
	expect(inout t, same_f64(y, f64(math.F64_MIN)) && e == 0)
	y, e = math.normalize_f64(f64(-3))
	expect(inout t, same_f64(y, f64(-3)) && e == 0)

	y32, e32 := math.normalize_f32(f32(1.401298464324817e-45))
	expect(inout t, same_f32(y32, f32(1.1754943508222875e-38)) && e32 == -23)
	return t
}

test_exp :: proc() -> Tally {
	t: Tally
	Case :: struct {
		x, want: f64,
	}
	cases := [?]Case{
		{0, 1},
		{-0.0, 1},
		{1, math.E},
		{-1, 0.36787944117144233},
		{0.5, 1.6487212707001282},
		{100, 2.6881171418161356e+43},
		{-700, 9.8596765437597708e-305},
		{709.78, 1.7928227943945155e+308},
		{710, math.INF_F64},
		{-745, 5e-324},
		{-746, 0},
		{math.INF_F64, math.INF_F64},
		{math.NEG_INF_F64, 0},
		{math.qnan_f64(), math.qnan_f64()},
	}
	for c in cases {
		got := math.exp_f64(c.x)
		expect(inout t, within_ulps_f64(got, c.want))
	}
	expect(inout t, within_ulps_f32(math.exp_f32(f32(1)), f32(math.E)))
	expect(inout t, same_f32(math.exp_f32(math.NEG_INF_F32), f32(0)))
	expect(inout t, same_f32(math.exp_f32(f32(89)), math.INF_F32))
	return t
}

test_ln :: proc() -> Tally {
	t: Tally
	Case :: struct {
		x, want: f64,
	}
	cases := [?]Case{
		{1, 0},
		{2, math.LN2},
		{10, math.LN10},
		{0.5, -math.LN2},
		{1e-300, -690.77552789821368},
		{5e-324, -744.44007192138122},
		{1e300, 690.77552789821368},
		{0, math.NEG_INF_F64},
		{-0.0, math.NEG_INF_F64},
		{-1, math.qnan_f64()},
		{math.INF_F64, math.INF_F64},
		{math.NEG_INF_F64, math.qnan_f64()},
		{math.qnan_f64(), math.qnan_f64()},
	}
	for c in cases {
		got := math.ln_f64(c.x)
		expect(inout t, within_ulps_f64(got, c.want))
	}
	expect(inout t, within_ulps_f32(math.ln_f32(f32(2)), f32(math.LN2)))
	expect(inout t, same_f32(math.ln_f32(f32(0)), math.NEG_INF_F32))
	expect(inout t, math.is_nan_f32(math.ln_f32(f32(-1))))
	return t
}

test_log1p :: proc() -> Tally {
	t: Tally
	Case :: struct {
		x, want: f64,
	}
	cases := [?]Case{
		{0, 0},
		{-0.0, -0.0},
		{1e-10, 9.9999999995000007e-11},
		{-1e-300, -1e-300},
		{-0.5, -math.LN2},
		{1, math.LN2},
		{1e300, 690.77552789821368},
		{-1, math.NEG_INF_F64},
		{-2, math.qnan_f64()},
		{math.INF_F64, math.INF_F64},
		{math.NEG_INF_F64, math.qnan_f64()},
		{math.qnan_f64(), math.qnan_f64()},
	}
	for c in cases {
		got := math.log1p_f64(c.x)
		expect(inout t, within_ulps_f64(got, c.want))
	}
	expect(inout t, within_ulps_f32(math.log1p_f32(f32(1)), f32(math.LN2)))
	expect(inout t, same_f32(math.log1p_f32(f32(-1)), math.NEG_INF_F32))
	return t
}

test_pow :: proc() -> Tally {
	t: Tally
	Case :: struct {
		x, y, want: f64,
	}
	cases := [?]Case{
		{2, 0.5, math.SQRT_TWO},
		{10, -3, 0.001},
		{2.5, 3.5, 24.705294220065465},
		{1.0000001, 1e7, 2.7182816941320818},
		{-2, 3, -8},
		{-2, -3, -0.125},
		{2, -1074, 5e-324},
		{0.5, -1074, math.INF_F64},
		{math.qnan_f64(), 0, 1},
		{math.qnan_f64(), -0.0, 1},
		{1, math.qnan_f64(), 1},
		{1, math.INF_F64, 1},
		{-1, math.INF_F64, 1},
		{-1, math.NEG_INF_F64, 1},
		{0, -1, math.INF_F64},
		{-0.0, -1, math.NEG_INF_F64},
		{-0.0, -2, math.INF_F64},
		{0, -0.5, math.INF_F64},
		{-0.0, math.NEG_INF_F64, math.INF_F64},
		{-0.0, 3, -0.0},
		{-0.0, 2, 0},
		{-0.0, 0.5, 0},
		{-2, 0.5, math.qnan_f64()},
		{0.5, math.NEG_INF_F64, math.INF_F64},
		{2, math.NEG_INF_F64, 0},
		{0.5, math.INF_F64, 0},
		{2, math.INF_F64, math.INF_F64},
		{math.NEG_INF_F64, -3, -0.0},
		{math.NEG_INF_F64, -2, 0},
		{math.NEG_INF_F64, 3, math.NEG_INF_F64},
		{math.NEG_INF_F64, 2, math.INF_F64},
		{math.INF_F64, -1, 0},
		{math.INF_F64, 0.5, math.INF_F64},
		{math.qnan_f64(), 1, math.qnan_f64()},
		{2, math.qnan_f64(), math.qnan_f64()},
	}
	for c in cases {
		got := math.pow_f64(c.x, c.y)
		expect(inout t, within_ulps_f64(got, c.want))
	}
	expect(inout t, within_ulps_f32(math.pow_f32(f32(2), 0.5), f32(math.SQRT_TWO)))
	expect(inout t, same_f32(math.pow_f32(f32(-0.0), -1), math.NEG_INF_F32))
	return t
}

test_erf :: proc() -> Tally {
	t: Tally
	Case :: struct {
		x, want: f64,
	}
	cases := [?]Case{
		{0, 0},
		{-0.0, -0.0},
		{0.1, 0.1124629160182849},
		{0.5, 0.52049987781304652},
		{-1, -0.84270079294971489},
		{3, 0.99997790950300136},
		{6, 1},
		{math.INF_F64, 1},
		{math.NEG_INF_F64, -1},
		{math.qnan_f64(), math.qnan_f64()},
	}
	for c in cases {
		got := math.erf_f64(c.x)
		expect(inout t, within_ulps_f64(got, c.want))
	}
	expect(inout t, within_ulps_f32(math.erf_f32(f32(0.5)), f32(0.52049987781304652)))
	expect(inout t, same_f32(math.erf_f32(f32(-0.0)), f32(-0.0)))
	return t
}

test_gamma :: proc() -> Tally {
	t: Tally
	Case :: struct {
		x, want: f64,
	}
	cases := [?]Case{
		{0.5, 1.7724538509055161},
		{1, 1},
		{2, 1},
		{5, 24},
		{2.5, 1.329340388179137},
		{10.1, 454760.7514415856},
		{30, 8.8417619937397019e+30},
		{-0.5, -3.5449077018110322},
		{-2.5, -0.9453087204829419},
		{1e-10, 9999999999.4227848},
		{171.6, 1.5858969096672565e+308},
		{172, math.INF_F64},
		{0, math.INF_F64},
		{-0.0, math.NEG_INF_F64},
		{-1, math.qnan_f64()},
		{-2, math.qnan_f64()},
		{math.INF_F64, math.INF_F64},
		{math.NEG_INF_F64, math.qnan_f64()},
		{math.qnan_f64(), math.qnan_f64()},
	}
	for c in cases {
		got := math.gamma_f64(c.x)
		expect(inout t, within_ulps_f64(got, c.want))
	}
	expect(inout t, within_ulps_f32(math.gamma_f32(f32(0.5)), f32(1.7724538509055161)))
	expect(inout t, same_f32(math.gamma_f32(f32(5)), f32(24)))
	expect(inout t, same_f32(math.gamma_f32(f32(-0.0)), math.NEG_INF_F32))
	return t
}

test_cbrt :: proc() -> Tally {
	t: Tally
	Case :: struct {
		x, want: f64,
	}
	cases := [?]Case{
		{2, 1.2599210498948732},
		{-27, -3},
		{1e300, 1e100},
		{0.001, 0.1},
		{0, 0},
		{-0.0, -0.0},
		{math.INF_F64, math.INF_F64},
		{math.NEG_INF_F64, math.NEG_INF_F64},
		{math.qnan_f64(), math.qnan_f64()},
	}
	for c in cases {
		got := math.cbrt_f64(c.x)
		expect(inout t, within_ulps_f64(got, c.want))
	}
	expect(inout t, within_ulps_f32(math.cbrt_f32(f32(2)), f32(1.2599210498948732)))
	expect(inout t, same_f32(math.cbrt_f32(f32(-27)), f32(-3)))
	return t
}

test_divmod :: proc() -> Tally {
	t: Tally
	Case :: struct {
		x, y, div, mod: int,
	}
	cases := [?]Case{
		{7, 2, 3, 1},
		{-7, 2, -3, -1},
		{7, -2, -3, 1},
		{-7, -2, 3, -1},
		{6, 3, 2, 0},
		{0, 5, 0, 0},
	}
	for c in cases {
		div, mod := math.divmod(c.x, c.y)
		expect(inout t, div == c.div && mod == c.mod)
	}
	d8, m8 := math.divmod(i8(-128), i8(3))
	expect(inout t, d8 == -42 && m8 == -2)
	du, mu := math.divmod(u32(4_000_000_001), u32(10))
	expect(inout t, du == 400_000_000 && mu == 1)
	return t
}

test_gcd :: proc() -> Tally {
	t: Tally
	expect(inout t, math.gcd(int(12), int(18)) == 6)
	expect(inout t, math.gcd(int(-12), int(18)) == 6)
	expect(inout t, math.gcd(int(12), int(-18)) == 6)
	expect(inout t, math.gcd(int(-12), int(-18)) == 6)
	expect(inout t, math.gcd(int(17), int(5)) == 1)
	expect(inout t, math.gcd(int(0), int(5)) == 5)
	expect(inout t, math.gcd(int(-5), int(0)) == 5)
	expect(inout t, math.gcd(int(0), int(0)) == 0)
	expect(inout t, math.gcd(i64(1)<<40, i64(3)<<20) == i64(1)<<20)
	expect(inout t, math.gcd(u8(255), u8(51)) == 51)
	return t
}

test_factorial :: proc() -> Tally {
	t: Tally
	LAST :: 20
	want := 1
	for n in 0..=LAST {
		if n > 0 {
			want *= n
		}
		got := math.factorial(n)
		expect(inout t, got == want)
	}
	expect(inout t, math.factorial(12) == 479_001_600)
	expect(inout t, math.factorial(20) == 2_432_902_008_176_640_000)
	return t
}

test_step_smoothstep :: proc() -> Tally {
	t: Tally
	expect(inout t, math.step(f64(0.5), f64(0.25)) == 0)
	expect(inout t, math.step(f64(0.5), f64(0.5)) == 1)
	expect(inout t, math.step(f64(0.5), f64(0.75)) == 1)
	expect(inout t, math.step(int(3), int(2)) == 0)
	expect(inout t, math.step(int(3), int(3)) == 1)
	expect(inout t, math.smoothstep(f64(0), f64(1), f64(-1)) == 0)
	expect(inout t, math.smoothstep(f64(0), f64(1), f64(0.25)) == 0.15625)
	expect(inout t, math.smoothstep(f64(0), f64(1), f64(0.5)) == 0.5)
	expect(inout t, math.smoothstep(f64(0), f64(1), f64(2)) == 1)
	expect(inout t, math.smoothstep(f64(10), f64(0), f64(2.5)) == 0.84375)
	expect(inout t, math.smoothstep(f32(2), f32(4), f32(3)) == 0.5)
	return t
}

test_lerp_unlerp_saturate :: proc() -> Tally {
	t: Tally
	expect(inout t, math.lerp(f64(0), f64(10), f64(0.25)) == 2.5)
	expect(inout t, math.lerp(f64(2), f64(4), f64(0)) == 2)
	expect(inout t, math.lerp(f64(2), f64(4), f64(1)) == 4)
	expect(inout t, math.lerp(f64(2), f64(4), f64(1.5)) == 5)
	expect(inout t, math.lerp(f32(-1), f32(1), f32(0.5)) == 0)
	expect(inout t, math.unlerp(f64(0), f64(10), f64(2.5)) == 0.25)
	expect(inout t, math.unlerp(f64(10), f64(20), f64(5)) == -0.5)
	expect(inout t, math.unlerp(f32(2), f32(4), f32(4)) == 1)
	expect(inout t, math.saturate(f64(-0.5)) == 0)
	expect(inout t, math.saturate(f64(0.5)) == 0.5)
	expect(inout t, math.saturate(f64(1.5)) == 1)
	expect(inout t, math.saturate(f32(2)) == 1)
	return t
}

test_sum_prod_cumsum :: proc() -> Tally {
	t: Tally
	ints := []int{1, 2, 3, 4}
	expect(inout t, math.sum(ints) == 10)
	expect(inout t, math.prod(ints) == 24)
	expect(inout t, math.sum([]int{}) == 0)
	expect(inout t, math.prod([]int{}) == 1)
	expect(inout t, math.sum([]f64{0.5, 0.25, -2}) == -1.25)
	expect(inout t, math.prod([]f64{0.5, 0.25, -2}) == -0.25)

	dst: [4]int
	out := math.cumsum(inout dst[:], ints[:])
	expect(inout t, out == 4)
	expect(inout t, dst[0] == 1 && dst[1] == 3 && dst[2] == 6 && dst[3] == 10)
	short: [2]int
	out = math.cumsum(inout short[:], ints[:])
	expect(inout t, out == 2)
	expect(inout t, short[0] == 1 && short[1] == 3)
	out = math.cumsum(inout dst[:0], ints[:])
	expect(inout t, out == 0)

	inplace := [4]f32{1, 2, 3, 4}
	math.cumsum_inplace(inout inplace[:])
	expect(inout t, inplace[0] == 1 && inplace[1] == 3 && inplace[2] == 6 && inplace[3] == 10)
	return t
}

test_power_of_two :: proc() -> Tally {
	t: Tally
	BITS :: 64
	for k in 0..<BITS-1 {
		p := int(1) << uint(k)
		expect(inout t, math.is_power_of_two(p))
		expect(inout t, math.next_power_of_two(p) == p)
		if k > 0 && k < BITS-2 {
			expect(inout t, !math.is_power_of_two(p+1))
			expect(inout t, math.next_power_of_two(p+1) == p<<1)
		}
	}
	expect(inout t, !math.is_power_of_two(0))
	expect(inout t, !math.is_power_of_two(-4))
	expect(inout t, !math.is_power_of_two(min(int)))
	expect(inout t, !math.is_power_of_two(max(int)))
	expect(inout t, math.next_power_of_two(0) == 1)
	expect(inout t, math.next_power_of_two(-5) == 1)
	expect(inout t, math.next_power_of_two(min(int)) == 1)
	expect(inout t, math.next_power_of_two(1000) == 1024)
	return t
}

test_to_radians_to_degrees :: proc() -> Tally {
	t: Tally
	expect(inout t, within_ulps_f64(math.to_radians_f64(f64(180)), f64(math.PI)))
	expect(inout t, within_ulps_f64(math.to_radians_f64(f64(45)), f64(math.PI/4)))
	expect(inout t, within_ulps_f64(math.to_radians_f64(f64(-90)), f64(-math.PI/2)))
	expect(inout t, within_ulps_f64(math.to_degrees_f64(f64(math.PI)), f64(180)))
	expect(inout t, same_f64(math.to_degrees_f64(f64(1)), f64(math.DEG_PER_RAD)))
	expect(inout t, same_f64(math.to_radians_f64(f64(0)), f64(0)))
	expect(inout t, same_f64(math.to_degrees_f64(f64(-0.0)), f64(-0.0)))
	expect(inout t, same_f64(math.to_radians_f64(math.NEG_INF_F64), math.NEG_INF_F64))
	expect(inout t, within_ulps_f32(math.to_radians_f32(f32(180)), f32(math.PI)))
	expect(inout t, within_ulps_f32(math.to_degrees_f32(f32(math.PI)), f32(180)))
	return t
}

test_pow2 :: proc() -> Tally {
	t: Tally
	v64 := f64(1)
	for k in 0..=1024 {
		got := math.pow2_f64(k)
		expect(inout t, same_f64(got, v64))
		v64 *= 2
	}
	v64 = 1
	for k := 0; k >= -1074; k -= 1 {
		got := math.pow2_f64(k)
		expect(inout t, same_f64(got, v64))
		v64 *= 0.5
	}
	expect(inout t, same_f64(math.pow2_f64(-1075), f64(0)))
	expect(inout t, same_f64(math.pow2_f64(-1076), f64(0)))
	expect(inout t, same_f64(math.pow2_f64(min(int)), f64(0)))
	expect(inout t, same_f64(math.pow2_f64(max(int)), math.INF_F64))

	v32 := f32(1)
	for k in 0..=128 {
		got := math.pow2_f32(k)
		expect(inout t, same_f32(got, v32))
		v32 *= 2
	}
	v32 = 1
	for k := 0; k >= -149; k -= 1 {
		got := math.pow2_f32(k)
		expect(inout t, same_f32(got, v32))
		v32 *= 0.5
	}
	expect(inout t, same_f32(math.pow2_f32(-150), f32(0)))
	expect(inout t, same_f32(math.pow2_f32(-151), f32(0)))
	expect(inout t, same_f32(math.pow2_f32(-1000), f32(0)))
	expect(inout t, same_f32(math.pow2_f32(max(int)), math.INF_F32))
	return t
}

test_mod_exact :: proc() -> Tally {
	t: Tally
	cases := [?]Binary_Case{
		{1e17, 3, 1},
		{1e308, 1e-308, 3.498445546245627e-309},
		{-7, 3, -1},
		{7, -3, 1},
		{-7, -3, -1},
		{5.5, 2, 1.5},
		{-6, 3, -0.0},
		{6, -3, 0},
		{3, 1e308, 3},
		{math.F64_MAX, 3, 2},
		{math.F64_MAX, 1e-300, 2.589523889680434e-302},
		{math.F64_MAX, 5e-324, 0},
		{2.5e-323, 1.5e-323, 1e-323},
		{1, 1.5e-323, 5e-324},
		{math.F64_MIN, 1.5e-323, 5e-324},
		{-math.F64_MIN, 7e-310, -5.5073858507208e-310},
		{1e-310, 7e-311, 3e-311},
	}
	for c in cases {
		got := math.mod_f64(c.x, c.y)
		expect(inout t, same_f64(got, c.want))
	}
	return t
}

test_mod_specials :: proc() -> Tally {
	t: Tally
	inf, ninf, nan := math.INF_F64, math.NEG_INF_F64, math.qnan_f64()
	cases := [?]Binary_Case{
		{0, 3, 0},
		{-0.0, 3, -0.0},
		{0, inf, 0},
		{-0.0, ninf, -0.0},
		{5, inf, 5},
		{-5, inf, -5},
		{5, ninf, 5},
		{inf, 3, nan},
		{ninf, 3, nan},
		{inf, inf, nan},
		{3, 0, nan},
		{3, -0.0, nan},
		{0, 0, nan},
		{nan, 3, nan},
		{3, nan, nan},
		{nan, inf, nan},
		{inf, nan, nan},
	}
	for c in cases {
		got := math.mod_f64(c.x, c.y)
		expect(inout t, same_f64(got, c.want))
	}
	return t
}

test_mod_narrow :: proc() -> Tally {
	t: Tally
	expect(inout t, same_f32(math.mod_f32(f32(1e10), 3), f32(1)))
	expect(inout t, same_f32(math.mod_f32(f32(-1e10), 3), f32(-1)))
	expect(inout t, same_f32(math.mod_f32(f32(3.4028234663852886e38), 3), f32(0)))
	return t
}

test_remainder_exact :: proc() -> Tally {
	t: Tally
	cases := [?]Binary_Case{
		{5, 2, 1},
		{3, 2, -1},
		{-5, 2, -1},
		{7, 2, -1},
		{1, 2, 1},
		{-1, 2, -1},
		{6, 3, 0},
		{-6, 3, -0.0},
		{1e17, 3, 1},
		{3, 1e308, 3},
		{math.F64_MAX, 3, -1},
		{math.F64_MAX, 5.992310449541053e307, -9.9792015476736e291},
		{math.F64_MAX, 1e308, -2.0230686513768431e307},
		{-math.F64_MAX, 1e308, 2.0230686513768431e307},
		{1e308, 1e-308, 3.498445546245627e-309},
		{2.5e-323, 1e-323, 5e-324},
		{3.5e-323, 1e-323, -5e-324},
		{math.F64_MIN, 1.5e-323, 5e-324},
	}
	for c in cases {
		got := math.remainder_f64(c.x, c.y)
		expect(inout t, same_f64(got, c.want))
	}
	return t
}

test_remainder_specials :: proc() -> Tally {
	t: Tally
	inf, ninf, nan := math.INF_F64, math.NEG_INF_F64, math.qnan_f64()
	cases := [?]Binary_Case{
		{0, 3, 0},
		{-0.0, 3, -0.0},
		{-0.0, -3, -0.0},
		{0, inf, 0},
		{-0.0, ninf, -0.0},
		{5, inf, 5},
		{-5, ninf, -5},
		{inf, 3, nan},
		{ninf, 3, nan},
		{inf, inf, nan},
		{3, 0, nan},
		{3, -0.0, nan},
		{0, 0, nan},
		{nan, 3, nan},
		{3, nan, nan},
		{nan, inf, nan},
	}
	for c in cases {
		got := math.remainder_f64(c.x, c.y)
		expect(inout t, same_f64(got, c.want))
	}
	return t
}

test_remainder_narrow :: proc() -> Tally {
	t: Tally
	expect(inout t, same_f32(math.remainder_f32(f32(5), 2), f32(1)))
	expect(inout t, same_f32(math.remainder_f32(f32(1e10), 3), f32(1)))
	expect(inout t, same_f32(math.remainder_f32(f32(-6), 3), f32(-0.0)))
	expect(inout t, same_f32(math.remainder_f32(f32(3.4028234663852886e38), 3), f32(0)))
	return t
}

test_wrap_stays_below_y :: proc() -> Tally {
	t: Tally
	expect(inout t, same_f64(math.wrap(f64(-1e-20), f64(math.TAU)), f64(0)))
	expect(inout t, same_f32(math.wrap(f32(-1e-10), f32(math.TAU)), f32(0)))
	expect(inout t, same_f64(math.wrap(f64(-3), f64(2)), f64(1)))
	expect(inout t, same_f64(math.wrap(f64(1e17), f64(3)), f64(1)))
	expect(inout t, same_f64(math.wrap(f64(7.5), f64(2)), f64(1.5)))
	expect(inout t, within_ulps_f64(math.wrap(f64(-6), f64(math.TAU)), f64(0.28318530717958623)))
	return t
}

test_angle_diff_near_zero :: proc() -> Tally {
	t: Tally
	d64 := math.angle_diff(f64(1e-20), f64(0))
	expect(inout t, abs(d64) < 1e-15)
	d32 := math.angle_diff(f32(1e-10), f32(0))
	expect(inout t, abs(d32) < 1e-6)
	l64 := math.angle_lerp(f64(1e-20), f64(0), f64(0.5))
	expect(inout t, abs(l64) < 1e-15)
	l32 := math.angle_lerp(f32(1e-10), f32(0), f32(0.5))
	expect(inout t, abs(l32) < 1e-6)
	expect(inout t, within_ulps_f64(math.angle_diff(f64(3), f64(-3)), f64(0.28318530717958623)))
	return t
}

test_sincos_near_multiples_of_half_pi :: proc() -> Tally {
	t: Tally
	cases := [?]Sincos_Case{
		{1.5707963267948966, 1, 6.123233995736766e-17, 2, -6.123233995736766e-17},
		{6731237.680638236, -1, -1.4871569277433705e-14, 6, -1.4871569277433705e-14},
		{1e22, -0.8522008497671888, 0.523214785395139, 6, 0.5506189342358097},
		{math.F64_MAX, 0.004961954789184062, -0.9999876894265599, 4, -0.004961975150787273},
		{5.319372648326541e255, 1, -4.687165924254628e-19, 2, 4.687165924254628e-19},
	}
	for c in cases {
		s, co := math.sincos_f64(c.x)
		expect(inout t, within_ulps_f64(s, c.sin) && within_ulps_f64(co, c.cos))
		j, z := math._trig_reduce_f64(c.x)
		expect(inout t, j == c.j && within_ulps_f64(z, c.z, 1))
	}
	return t
}

test_cbrt_subnormal :: proc() -> Tally {
	t: Tally
	Case :: struct {
		x, want: f64,
	}
	cases := [?]Case{
		{5e-324, 1.7031839360032603e-108},
		{1e-320, 2.1544266950262728e-107},
		{1e-310, 4.641588833612774e-104},
		{-1e-310, -4.641588833612774e-104},
		{-math.F64_MIN, -2.812644285236262e-103},
		{-0.0, -0.0},
		{0, 0},
	}
	for c in cases {
		got := math.cbrt_f64(c.x)
		expect(inout t, within_ulps_f64(got, c.want))
	}
	return t
}

test_lgamma_interval_bounds :: proc() -> Tally {
	t: Tally
	Case :: struct {
		x, want: f64,
	}
	cases := [?]Case{
		{0.2, 1.5240638224307845},
		{0.21, 1.4724463831599772},
		{0.7, 0.26086724653166654},
		{1.1934, -0.083438752131070423},
		{1.2, -0.085374090003315833},
		{1.22, -0.090903361844300284},
		{1.5, -0.12078223763524522},
	}
	for c in cases {
		got, sign := math.lgamma_f64(c.x)
		expect(inout t, within_ulps_f64(got, c.want) && sign == 1)
	}
	return t
}

test_lgamma_specials :: proc() -> Tally {
	t: Tally
	Case :: struct {
		x, want: f64,
		sign:    int,
	}
	cases := [?]Case{
		{0, math.INF_F64, 1},
		{-0.0, math.INF_F64, -1},
		{math.INF_F64, math.INF_F64, 1},
		// As in C, not Go: lgamma(-Inf) = +Inf.
		{math.NEG_INF_F64, math.INF_F64, 1},
	}
	for c in cases {
		got, sign := math.lgamma_f64(c.x)
		expect(inout t, same_f64(got, c.want) && sign == c.sign)
	}
	got, _ := math.lgamma_f64(math.qnan_f64())
	expect(inout t, math.is_nan_f64(got))
	return t
}

test_erfc_middle_interval :: proc() -> Tally {
	t: Tally
	Case :: struct {
		x, want: f64,
	}
	cases := [?]Case{
		{0.3, 0.67137324054087255},
		{0.7, 0.32219880616258156},
		{0.81864689988550188, 0.24696952301120867},
		{-0.5, 1.5204998778130465},
	}
	for c in cases {
		got := math.erfc_f64(c.x)
		expect(inout t, within_ulps_f64(got, c.want))
	}
	return t
}

test_pow10_correctly_rounded :: proc() -> Tally {
	t: Tally
	for i in 0..<len(pow10_literals) {
		want := pow10_literals[i]
		n := i - 323
		got := math.pow10_f64(f64(n))
		expect(inout t, same_f64(got, want))
	}
	return t
}

test_log_exact_powers :: proc() -> Tally {
	t: Tally
	for k in -1022..=1023 {
		got := math.log2_f64(math.ldexp_f64(f64(1), k))
		expect(inout t, got == f64(k))
	}
	for i in 0..<len(pow10_literals) {
		x := pow10_literals[i]
		n := i - 323
		if n < -307 {
			continue
		}
		got := math.log10_f64(x)
		expect(inout t, got == f64(n))
	}
	expect(inout t, math.log10_f64(f64(1000)) == 3)
	expect(inout t, math.log10_f64(f64(1e15)) == 15)
	expect(inout t, math.log_f64(f64(1000), 10) == 3)
	expect(inout t, math.log_f64(f64(8), 2) == 3)
	return t
}

test_log_narrow_and_specials :: proc() -> Tally {
	t: Tally
	expect(inout t, same_f32(math.log2_f32(f32(8)), f32(3)))
	expect(inout t, same_f32(math.log10_f32(f32(1000)), f32(3)))
	expect(inout t, same_f32(math.log10_f32(f32(2)), f32(0.3010300099849701)))
	expect(inout t, same_f32(math.log2_f32(f32(10)), f32(3.321928024291992)))

	expect(inout t, same_f64(math.log2_f64(f64(0)), math.NEG_INF_F64))
	expect(inout t, same_f64(math.log2_f64(f64(-0.0)), math.NEG_INF_F64))
	expect(inout t, math.is_nan_f64(math.log2_f64(f64(-1))))
	expect(inout t, same_f64(math.log2_f64(math.INF_F64), math.INF_F64))
	expect(inout t, same_f64(math.log10_f64(f64(0)), math.NEG_INF_F64))
	expect(inout t, math.is_nan_f64(math.log10_f64(f64(-1))))
	expect(inout t, same_f64(math.log10_f64(math.INF_F64), math.INF_F64))
	return t
}

test_tan_hypot_narrow :: proc() -> Tally {
	t: Tally
	expect(inout t, same_f32(math.hypot_f32(f32(3), f32(4)), f32(5)))
	expect(inout t, same_f32(math.tan_f32(f32(1)), f32(1.5574077367782593)))
	return t
}

test_frexp_signed_zero :: proc() -> Tally {
	t: Tally
	f64v, e64 := math.frexp_f64(f64(-0.0))
	expect(inout t, same_f64(f64v, f64(-0.0)) && e64 == 0)
	f32v, e32 := math.frexp_f32(f32(-0.0))
	expect(inout t, same_f32(f32v, f32(-0.0)) && e32 == 0)
	p64, pe64 := math.frexp_f64(f64(0))
	expect(inout t, same_f64(p64, f64(0)) && pe64 == 0)
	return t
}

test_ldexp_exponent_overflow :: proc() -> Tally {
	t: Tally
	expect(inout t, same_f64(math.ldexp_f64(f64(2), max(int)), math.INF_F64))
	expect(inout t, same_f64(math.ldexp_f64(f64(-1), max(int)), math.NEG_INF_F64))
	expect(inout t, same_f64(math.ldexp_f64(f64(5e-324), max(int)), math.INF_F64))
	expect(inout t, same_f64(math.ldexp_f64(f64(0.5), min(int)), f64(0)))
	expect(inout t, same_f64(math.ldexp_f64(f64(-0.5), min(int)), f64(-0.0)))
	expect(inout t, same_f64(math.ldexp_f64(f64(5e-324), min(int)), f64(0)))
	expect(inout t, same_f64(math.ldexp_f64(f64(1), 1024), math.INF_F64))
	expect(inout t, same_f64(math.ldexp_f64(f64(1), -1074), f64(5e-324)))
	expect(inout t, same_f64(math.ldexp_f64(f64(1), -1075), f64(0)))
	return t
}

test_float_constants_exact :: proc() -> Tally {
	t: Tally
	expect(inout t, f64(math.F32_MAX) == 3.4028234663852886e38)
	expect(inout t, f64(math.F32_MIN) == 1.1754943508222875e-38)
	expect(inout t, f64(math.F32_EPSILON) == 1.1920928955078125e-7)
	expect(inout t, math.is_nan_f32(math.qnan_f32()) && !math.sign_bit_f32(math.qnan_f32()))
	expect(inout t, math.is_nan_f32(math.snan_f32()) && !math.sign_bit_f32(math.snan_f32()))
	expect(inout t, math.is_nan_f64(math.qnan_f64()) && !math.sign_bit_f64(math.qnan_f64()))
	return t
}

test_remap_clamped_reversed :: proc() -> Tally {
	t: Tally
	expect(inout t, math.remap_clamped(f64(0.25), f64(0), f64(1), f64(10), f64(0)) == 7.5)
	expect(inout t, math.remap_clamped(f64(2), f64(0), f64(1), f64(10), f64(0)) == 0)
	expect(inout t, math.remap_clamped(f64(-1), f64(0), f64(1), f64(10), f64(0)) == 10)
	expect(inout t, math.remap_clamped(f64(2), f64(0), f64(1), f64(10), f64(20)) == 20)
	expect(inout t, math.remap_clamped(f32(0.25), f32(0), f32(1), f32(10), f32(0)) == 7.5)
	expect(inout t, math.remap_clamped_integer(i32(5), i32(0), i32(10), i32(100), i32(0)) == 50)
	expect(inout t, math.remap_clamped_integer(i32(15), i32(0), i32(10), i32(100), i32(0)) == 0)
	expect(inout t, math.remap_clamped_integer(i32(15), i32(0), i32(10), i32(0), i32(100)) == 100)
	return t
}

test_binomial_range :: proc() -> Tally {
	t: Tally
	expect(inout t, math.binomial(0, 0) == 1)
	expect(inout t, math.binomial(5, 2) == 10)
	expect(inout t, math.binomial(3, 5) == 0)
	expect(inout t, math.binomial(5, -1) == 0)
	expect(inout t, math.binomial(33, 16) == 1166803110)
	expect(inout t, math.binomial(62, 31) == 465428353255261088)
	expect(inout t, math.binomial(66, 33) == 7219428434016265740)
	return t
}

test_lcm_sign_and_zero :: proc() -> Tally {
	t: Tally
	expect(inout t, math.lcm(int(4), int(6)) == 12)
	expect(inout t, math.lcm(int(-4), int(6)) == 12)
	expect(inout t, math.lcm(int(4), int(-6)) == 12)
	expect(inout t, math.lcm(i64(-3), i64(-5)) == 15)
	expect(inout t, math.lcm(int(0), int(5)) == 0)
	expect(inout t, math.lcm(int(0), int(0)) == 0)
	return t
}

test_trig_large_arguments :: proc() -> Tally {
	t: Tally
	expect(inout t, within_ulps_f64(math.sin_f64(f64(1e22)), f64(-0.8522008497671888)))
	expect(inout t, within_ulps_f64(math.cos_f64(f64(1e22)), f64(0.523214785395139)))
	expect(inout t, within_ulps_f64(math.sin_f64(f64(math.F64_MAX)), f64(0.004961954789184062)))
	expect(inout t, within_ulps_f64(math.cos_f64(f64(math.F64_MAX)), f64(-0.9999876894265599)))
	expect(inout t, within_ulps_f32(math.sin_f32(f32(1e22)), f32(-0.734081506729126)))
	expect(inout t, within_ulps_f32(math.cos_f32(f32(1e22)), f32(0.6790613532066345)))
	return t
}

test_sign_nan :: proc() -> Tally {
	t: Tally
	expect(inout t, math.is_nan_f32(math.sign_f32(math.qnan_f32())))
	expect(inout t, math.is_nan_f64(math.sign_f64(math.qnan_f64())))
	expect(inout t, same_f64(math.sign_f64(f64(-0.0)), f64(0)))
	expect(inout t, same_f64(math.sign_f64(f64(-2.5)), f64(-1)))
	expect(inout t, same_f64(math.sign_f64(math.INF_F64), f64(1)))
	return t
}

test_remap_integer_overflow :: proc() -> Tally {
	t: Tally
	expect(inout t, math.remap_integer(i8(-100), i8(-128), i8(127), i8(127), i8(-128)) == 99)
	expect(inout t, math.remap_integer(u8(200), u8(0), u8(255), u8(0), u8(100)) == 78)
	expect(inout t, math.remap_integer(i16(30000), i16(-32768), i16(32767), i16(-32768), i16(32767)) == 30000)
	expect(inout t, math.remap_integer(i32(1_000_000), i32(0), i32(2_000_000), i32(0), i32(1_000_000)) == 500_000)
	expect(inout t, math.remap_integer(i32(-7), i32(-10), i32(10), i32(100), i32(-100)) == 70)
	expect(inout t, math.remap_integer(i32(7), i32(max(i32)), i32(max(i32)), i32(min(i32)), i32(max(i32))) == -1)
	expect(inout t, math.remap_integer(u32(4_000_000_000), u32(0), u32(4_000_000_000), u32(0), u32(4_000_000_000)) == 4_000_000_000)
	expect(inout t, math.remap_integer(u32(1_000_000_000), u32(0), u32(4_000_000_000), u32(4_000_000_000), u32(0)) == 3_000_000_000)
	expect(inout t, math.remap_integer(int(-1), int(0), int(3), int(0), int(10)) == -3)
	expect(inout t, math.remap_integer(i64(-5), i64(-10), i64(10), i64(min(i64)), i64(max(i64))) == -4611686018427387905)
	expect(inout t, math.remap_integer(u64(18_000_000_000_000_000_000), u64(0), u64(max(u64)), u64(0), u64(max(u64))) == 18_000_000_000_000_000_000)
	expect(inout t, math.remap(f64(0.25), f64(0), f64(1), f64(10), f64(0)) == 7.5)
	return t
}

test_remap_clamped_integer_range :: proc() -> Tally {
	t: Tally
	expect(inout t, math.remap_clamped_integer(u8(200), u8(0), u8(100), u8(0), u8(255)) == 255)
	expect(inout t, math.remap_clamped_integer(u8(200), u8(100), u8(0), u8(0), u8(255)) == 0)
	expect(inout t, math.remap_clamped_integer(i8(100), i8(0), i8(50), i8(0), i8(100)) == 100)
	expect(inout t, math.remap_clamped_integer(i8(-100), i8(0), i8(50), i8(0), i8(100)) == 0)
	expect(inout t, math.remap_clamped_integer(i8(-100), i8(0), i8(50), i8(100), i8(0)) == 100)
	expect(inout t, math.remap_clamped_integer(i32(max(i32)), i32(0), i32(10), i32(0), i32(1_000_000_000)) == 1_000_000_000)
	expect(inout t, math.remap_clamped_integer(i64(max(i64)), i64(0), i64(2), i64(min(i64)), i64(max(i64))) == max(i64))
	expect(inout t, math.remap_clamped_integer(i64(min(i64)), i64(0), i64(2), i64(min(i64)), i64(max(i64))) == min(i64))
	return t
}

test_transcendental_edge_cases :: proc() -> Tally {
	t: Tally
	expect(inout t, same_f64(math.sin_f64(f64(0.0)), f64(0.0)))
	expect(inout t, same_f64(math.sin_f64(f64(-0.0)), f64(-0.0)))
	expect(inout t, math.is_nan_f64(math.sin_f64(math.INF_F64)))
	expect(inout t, math.is_nan_f64(math.sin_f64(math.NEG_INF_F64)))
	expect(inout t, math.is_nan_f64(math.sin_f64(math.qnan_f64())))

	expect(inout t, same_f64(math.cos_f64(f64(0.0)), f64(1.0)))
	expect(inout t, same_f64(math.cos_f64(f64(-0.0)), f64(1.0)))
	expect(inout t, math.is_nan_f64(math.cos_f64(math.INF_F64)))
	expect(inout t, math.is_nan_f64(math.cos_f64(math.NEG_INF_F64)))
	expect(inout t, math.is_nan_f64(math.cos_f64(math.qnan_f64())))

	expect(inout t, same_f64(math.exp_f64(f64(0.0)), f64(1.0)))
	expect(inout t, same_f64(math.exp_f64(math.INF_F64), math.INF_F64))
	expect(inout t, same_f64(math.exp_f64(math.NEG_INF_F64), f64(0.0)))
	expect(inout t, math.is_nan_f64(math.exp_f64(math.qnan_f64())))
	expect(inout t, within_ulps_f64(math.exp_f64(f64(-744.0)), f64(0h0000000000000002), 1))
	expect(inout t, within_ulps_f64(math.exp_f64(f64(-708.9447968055058)), f64(0h00093f05a02b6a4d), 1))
	expect(inout t, within_ulps_f64(math.exp_f64(f64(709.78271289338397)), f64(0h7fefffffffffff2a), 1))
	expect(inout t, same_f64(math.exp_f64(f64(710.0)), math.INF_F64))
	expect(inout t, same_f64(math.exp_f64(f64(-746.0)), f64(0.0)))

	expect(inout t, same_f64(math.pow_f64(f64(1.0), math.qnan_f64()), f64(1.0)))
	expect(inout t, same_f64(math.pow_f64(math.qnan_f64(), f64(0.0)), f64(1.0)))
	expect(inout t, same_f64(math.pow_f64(f64(-1.0), math.INF_F64), f64(1.0)))
	expect(inout t, same_f64(math.pow_f64(f64(-1.0), math.NEG_INF_F64), f64(1.0)))
	expect(inout t, same_f64(math.pow_f64(f64(-1.0), math.F64_MAX), f64(1.0)))
	expect(inout t, same_f64(math.pow_f64(f64(-1.0), -math.F64_MAX), f64(1.0)))
	expect(inout t, same_f64(math.pow_f64(f64(-0.0), f64(3.0)), f64(-0.0)))
	expect(inout t, same_f64(math.pow_f64(f64(-0.0), f64(2.0)), f64(0.0)))
	expect(inout t, same_f64(math.pow_f64(f64(-0.0), f64(-3.0)), math.NEG_INF_F64))
	expect(inout t, same_f64(math.pow_f64(f64(-0.0), f64(-2.0)), math.INF_F64))
	expect(inout t, math.is_nan_f64(math.pow_f64(f64(-2.0), f64(1.5))))
	expect(inout t, within_ulps_f64(math.pow_f64(f64(0h773e5069e2019ae5), f64(0hbff27c83ae0f5e7c)), f64(0h000bcfabf43bda49), 2))
	when ODIN_ARCH == .wasm32 || ODIN_ARCH == .wasm64p32 || ODIN_OS == .Freestanding {
		expect(inout t, within_ulps_f64(math.pow_f64(f64(0h3feffffffffff4fb), f64(0h431ecb38a5670b12)), f64(0h02bda78c4334815e), 1))
	}
	return t
}

all_vectors :: proc() -> int {
	failed := 0
	failed += report("test_classify_f32", test_classify_f32())
	failed += report("test_classify_f64", test_classify_f64())
	failed += report("test_trunc_f32", test_trunc_f32())
	failed += report("test_trunc_f64", test_trunc_f64())
	failed += report("test_round_f32", test_round_f32())
	failed += report("test_round_f64", test_round_f64())
	failed += report("test_nan32", test_nan32())
	failed += report("test_nan64", test_nan64())
	failed += report("test_acos", test_acos())
	failed += report("test_acosh", test_acosh())
	failed += report("test_asin", test_asin())
	failed += report("test_asinh", test_asinh())
	failed += report("test_atan", test_atan())
	failed += report("test_atanh", test_atanh())
	failed += report("test_atan2", test_atan2())
	failed += report("test_cos", test_cos())
	failed += report("test_cosh", test_cosh())
	failed += report("test_sin", test_sin())
	failed += report("test_sinh", test_sinh())
	failed += report("test_sqrt", test_sqrt())
	failed += report("test_tan", test_tan())
	failed += report("test_tanh", test_tanh())
	failed += report("test_large_cos", test_large_cos())
	failed += report("test_large_sin", test_large_sin())
	failed += report("test_large_tan", test_large_tan())
	failed += report("test_floor_divmod", test_floor_divmod())
	failed += report("test_remap", test_remap())
	failed += report("test_bias_gain", test_bias_gain())
	failed += report("test_modf", test_modf())
	failed += report("test_pow10", test_pow10())
	failed += report("test_floor_ceil", test_floor_ceil())
	failed += report("test_copy_sign_sign_bit", test_copy_sign_sign_bit())
	failed += report("test_is_nan_is_inf", test_is_nan_is_inf())
	failed += report("test_ilogb_logb", test_ilogb_logb())
	failed += report("test_normalize", test_normalize())
	failed += report("test_exp", test_exp())
	failed += report("test_ln", test_ln())
	failed += report("test_log1p", test_log1p())
	failed += report("test_pow", test_pow())
	failed += report("test_erf", test_erf())
	failed += report("test_gamma", test_gamma())
	failed += report("test_cbrt", test_cbrt())
	failed += report("test_divmod", test_divmod())
	failed += report("test_gcd", test_gcd())
	failed += report("test_factorial", test_factorial())
	failed += report("test_step_smoothstep", test_step_smoothstep())
	failed += report("test_lerp_unlerp_saturate", test_lerp_unlerp_saturate())
	failed += report("test_sum_prod_cumsum", test_sum_prod_cumsum())
	failed += report("test_power_of_two", test_power_of_two())
	failed += report("test_to_radians_to_degrees", test_to_radians_to_degrees())
	failed += report("test_pow2", test_pow2())
	failed += report("test_mod_exact", test_mod_exact())
	failed += report("test_mod_specials", test_mod_specials())
	failed += report("test_mod_narrow", test_mod_narrow())
	failed += report("test_remainder_exact", test_remainder_exact())
	failed += report("test_remainder_specials", test_remainder_specials())
	failed += report("test_remainder_narrow", test_remainder_narrow())
	failed += report("test_wrap_stays_below_y", test_wrap_stays_below_y())
	failed += report("test_angle_diff_near_zero", test_angle_diff_near_zero())
	failed += report("test_sincos_near_multiples_of_half_pi", test_sincos_near_multiples_of_half_pi())
	failed += report("test_cbrt_subnormal", test_cbrt_subnormal())
	failed += report("test_lgamma_interval_bounds", test_lgamma_interval_bounds())
	failed += report("test_lgamma_specials", test_lgamma_specials())
	failed += report("test_erfc_middle_interval", test_erfc_middle_interval())
	failed += report("test_pow10_correctly_rounded", test_pow10_correctly_rounded())
	failed += report("test_log_exact_powers", test_log_exact_powers())
	failed += report("test_log_narrow_and_specials", test_log_narrow_and_specials())
	failed += report("test_tan_hypot_narrow", test_tan_hypot_narrow())
	failed += report("test_frexp_signed_zero", test_frexp_signed_zero())
	failed += report("test_ldexp_exponent_overflow", test_ldexp_exponent_overflow())
	failed += report("test_float_constants_exact", test_float_constants_exact())
	failed += report("test_remap_clamped_reversed", test_remap_clamped_reversed())
	failed += report("test_binomial_range", test_binomial_range())
	failed += report("test_lcm_sign_and_zero", test_lcm_sign_and_zero())
	failed += report("test_trig_large_arguments", test_trig_large_arguments())
	failed += report("test_sign_nan", test_sign_nan())
	failed += report("test_remap_integer_overflow", test_remap_integer_overflow())
	failed += report("test_remap_clamped_integer_range", test_remap_clamped_integer_range())
	failed += report("test_transcendental_edge_cases", test_transcendental_edge_cases())
	failed += report("test_nextafter", test_nextafter())
	failed += report("test_count_digits", test_count_digits())
	return failed
}
