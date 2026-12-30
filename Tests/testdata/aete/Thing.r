/*
 The old dictionaries of an application that does not exist, "Thing".

 Thing.rsrc is this file as Rez compiles it, with the template of Apple
 for an 'aete' resource (AEUserTermTypes.r). Scripts/update-aete.sh
 writes it again.

 The resource 0 has what a reader must tell apart. What the compiler of
 Apple makes of it was asked to the compiler: it is at the right.

   polish            a command with a direct parameter;
                     the keyword 'with' comes twice        → with
   count widgets     a command with no direct parameter,
                     which the second suite defines again  → tally
   widget, widgets   a class, and its plural name in a second class;
                     the second suite names the class again → gadget
   <Inheritance>     a property with the code 'c@#!' that is no plural
   weight            a property that the second suite names again → mass;
                     a second property has this name, with another code
   label, caption    a class and a property with one code  → label
   bolts             a class that has a plural name only   → bolts
   matte             the name of two enumerators, in two enumerations
   red               an enumerator that the second suite names again → crimson
   dull              the code of matte, in a third enumeration

 The resources 128 and 1 are for the choice between resources: one more
 in English, which comes first in the file, and one in French.

 The file has two icons too, and the bundle resources that tell which
 one is the icon of the application. The numbers are crossed, so that
 a reader that takes the first icon, or the icon 128, is wrong:

   FREF 128   TEXT, icon 1  ┐                  ICN# 128, icl8 128   a sheet of paper
   FREF 129   APPL, icon 0  ┤  BNDL 128        ICN# 129, icl8 129   a diamond with four
                            └  icon 0 → 129                        colours, white in the
                               icon 1 → 128                        middle

 Where the diamond is not drawn, its 'icl8' resource has the colour
 42: a reader must not keep it.
*/

#include <CoreServices/CoreServices.r>

#define EventFlags replyRequired, singleItem, notEnumerated, notTightBindingFunction, enumsAreConstants, enumListCanRepeat, replyIsValue, reserved, reserved, reserved, reserved, reserved, verbEvent, reserved, reserved, reserved
#define DirectFlags singleItem, notEnumerated, doesntChangeState, enumsAreConstants, enumListCanRepeat, directParamIsValue, directParamIsTarget, reserved, reserved, reserved, reserved, reserved, reserved, reserved, reserved
#define ParameterFlags optional, singleItem, notEnumerated, reserved, enumsAreConstants, enumListCanRepeat, paramIsValue, notParamIsTarget, reserved, reserved, reserved, reserved, prepositionParam, notFeminine, notMasculine, singular
#define PropertyFlags reserved, singleItem, notEnumerated, readWrite, enumsAreConstants, enumListCanRepeat, propertyIsValue, reserved, reserved, reserved, reserved, reserved, noApostrophe, notFeminine, notMasculine
#define NoClasses { }
#define NoComparisons { }
#define NoEvents { }
#define NoEnumerations { }

resource 'aete' (128, "More") {
	0x1, 0x0, english, roman,
	{
		"More Suite", "Words of a second resource.", 'more', 1, 1,
		NoEvents,
		{
			"gizmo", 'wdgt', "The resource 0 names this class.", { }, { },
			"knob", 'knob', "A class of this resource only.", { }, { }
		},
		NoComparisons,
		NoEnumerations
	}
};

resource 'aete' (0, "Thing") {
	0x1, 0x0, english, roman,
	{
		"Thing Suite", "The words of Thing.", 'thng', 1, 1,
		{
			"polish", "Polish a widget.", 'thng', 'plsh',
			noReply, "", EventFlags,
			'obj ', "The widget to polish.", directParamRequired, DirectFlags,
			{
				"quickly", 'quik', 'bool', "Do it fast?", ParameterFlags,
				"with", 'with', 'TEXT', "The wax.", ParameterFlags,
				"with wax", 'with', 'TEXT', "The wax, in two words.", ParameterFlags
			},
			"count widgets", "How many widgets are there?", 'thng', 'cwdg',
			'long', "The number of widgets.", EventFlags,
			noParams, "", directParamOptional, DirectFlags,
			{
			}
		},
		{
			"widget", 'wdgt', "A widget.",
			{
				"weight", 'wght', 'long', "Its weight.", PropertyFlags, singular,
				"finish", 'fnsh', 'fnsh', "How it shines.", PropertyFlags, singular,
				"<Inheritance>", 'c@#!', 'cobj', "A widget is an object.", PropertyFlags, singular
			},
			{
				'part', { 'indx', 'name' }
			},
			"widgets", 'wdgt', "Every widget.",
			{
				"", 'c@#!', 'type', "", PropertyFlags, plural
			},
			{
			},
			"label", 'labl', "A label on a part.", { }, { },
			"part", 'part', "A part of a widget.",
			{
				"weight", 'ptwt', 'long', "The weight of the part.", PropertyFlags, singular,
				"caption", 'labl', 'TEXT', "The text of its label.", PropertyFlags, singular
			},
			{
			},
			"bolts", 'bolt', "Every bolt. No class is named bolt.",
			{
				"", 'c@#!', 'type', "", PropertyFlags, plural
			},
			{
			}
		},
		{
			"is heavier than", 'hvy>', "One widget weighs more."
		},
		{
			'fnsh',
			{
				"matte", 'matt', "No shine.",
				"glossy", 'glos', "A shine."
			},
			'colr',
			{
				"matte", 'cmat', "A colour with no shine.",
				"red", 'red ', ""
			}
		},
		"Old Suite", "What an older Thing had.", 'old ', 1, 1,
		{
			"tally", "The older name of count widgets.", 'thng', 'cwdg',
			'long', "The number of widgets.", EventFlags,
			noParams, "", directParamOptional, DirectFlags,
			{
				"slowly", 'slow', 'bool', "", ParameterFlags
			}
		},
		{
			"gadget", 'wdgt', "The older name of a widget.",
			{
				"mass", 'wght', 'long', "The older name of its weight.", PropertyFlags, singular
			},
			{
			}
		},
		NoComparisons,
		{
			'colr',
			{
				"crimson", 'red ', "The older name of red."
			},
			'old ',
			{
				"dull", 'matt', "The code of matte, in another enumeration."
			}
		}
	}
};

resource 'aete' (1, "Truc") {
	0x1, 0x0, 1, roman,
	{
		"Suite Truc", "The words of Thing, in French.", 'thng', 1, 1,
		NoEvents,
		{
			"bidule", 'wdgt', "", { }, { },
			"bouton", 'btn ', "", { }, { }
		},
		NoComparisons,
		NoEnumerations
	}
};

resource 'BNDL' (128) {
	'thng', 0,
	{
		'ICN#', { 0, 129, 1, 128 },
		'FREF', { 0, 128, 1, 129 }
	}
};

resource 'FREF' (128) { 'TEXT', 1, "" };

resource 'FREF' (129) { 'APPL', 0, "" };

data 'ICN#' (128) {
	$"000000000000000003FFFFC00200004002000040020000400200004002000040"
	$"0200004002000040020000400200004002000040020000400200004002000040"
	$"0200004002000040020000400200004002000040020000400200004002000040"
	$"020000400200004002000040020000400200004003FFFFC00000000000000000"
	$"000000000000000003FFFFC003FFFFC003FFFFC003FFFFC003FFFFC003FFFFC0"
	$"03FFFFC003FFFFC003FFFFC003FFFFC003FFFFC003FFFFC003FFFFC003FFFFC0"
	$"03FFFFC003FFFFC003FFFFC003FFFFC003FFFFC003FFFFC003FFFFC003FFFFC0"
	$"03FFFFC003FFFFC003FFFFC003FFFFC003FFFFC003FFFFC00000000000000000"
};

data 'icl8' (128) {
	$"0000000000000000000000000000000000000000000000000000000000000000"
	$"0000000000000000000000000000000000000000000000000000000000000000"
	$"000000000000FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF000000000000"
	$"000000000000FFF5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5FF000000000000"
	$"000000000000FFF5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5FF000000000000"
	$"000000000000FFF5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5FF000000000000"
	$"000000000000FFF5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5FF000000000000"
	$"000000000000FFF5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5FF000000000000"
	$"000000000000FFF5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5FF000000000000"
	$"000000000000FFF5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5FF000000000000"
	$"000000000000FFF5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5FF000000000000"
	$"000000000000FFF5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5FF000000000000"
	$"000000000000FFF5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5FF000000000000"
	$"000000000000FFF5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5FF000000000000"
	$"000000000000FFF5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5FF000000000000"
	$"000000000000FFF5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5FF000000000000"
	$"000000000000FFF5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5FF000000000000"
	$"000000000000FFF5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5FF000000000000"
	$"000000000000FFF5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5FF000000000000"
	$"000000000000FFF5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5FF000000000000"
	$"000000000000FFF5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5FF000000000000"
	$"000000000000FFF5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5FF000000000000"
	$"000000000000FFF5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5FF000000000000"
	$"000000000000FFF5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5FF000000000000"
	$"000000000000FFF5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5FF000000000000"
	$"000000000000FFF5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5FF000000000000"
	$"000000000000FFF5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5FF000000000000"
	$"000000000000FFF5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5FF000000000000"
	$"000000000000FFF5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5F5FF000000000000"
	$"000000000000FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF000000000000"
	$"0000000000000000000000000000000000000000000000000000000000000000"
	$"0000000000000000000000000000000000000000000000000000000000000000"
};

data 'ICN#' (129) {
	$"0000000000018000000240000004200000081000001008000020040000400200"
	$"0080010001000080020000400400002008000010100000082000000440000002"
	$"4000000220000004100000080800001004000020020000400100008000800100"
	$"0040020000200400001008000008100000042000000240000001800000000000"
	$"00000000000180000003C0000007E000000FF000001FF800003FFC00007FFE00"
	$"00FFFF0001FFFF8003FFFFC007FFFFE00FFFFFF01FFFFFF83FFFFFFC7FFFFFFE"
	$"7FFFFFFE3FFFFFFC1FFFFFF80FFFFFF007FFFFE003FFFFC001FFFF8000FFFF00"
	$"007FFE00003FFC00001FF800000FF0000007E0000003C0000001800000000000"
};

data 'icl8' (129) {
	$"2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A"
	$"2A2A2A2A2A2A2A2A2A2A2A2A2A2A2AFFFF2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A"
	$"2A2A2A2A2A2A2A2A2A2A2A2A2A2AFF2305FF2A2A2A2A2A2A2A2A2A2A2A2A2A2A"
	$"2A2A2A2A2A2A2A2A2A2A2A2A2AFF23230505FF2A2A2A2A2A2A2A2A2A2A2A2A2A"
	$"2A2A2A2A2A2A2A2A2A2A2A2AFF232323050505FF2A2A2A2A2A2A2A2A2A2A2A2A"
	$"2A2A2A2A2A2A2A2A2A2A2AFF2323232305050505FF2A2A2A2A2A2A2A2A2A2A2A"
	$"2A2A2A2A2A2A2A2A2A2AFF23232323230505050505FF2A2A2A2A2A2A2A2A2A2A"
	$"2A2A2A2A2A2A2A2A2AFF232323232323050505050505FF2A2A2A2A2A2A2A2A2A"
	$"2A2A2A2A2A2A2A2AFF2323232323232305050505050505FF2A2A2A2A2A2A2A2A"
	$"2A2A2A2A2A2A2AFF23232323232323230505050505050505FF2A2A2A2A2A2A2A"
	$"2A2A2A2A2A2AFF232323232323232323050505050505050505FF2A2A2A2A2A2A"
	$"2A2A2A2A2AFF2323232323232323232305050505050505050505FF2A2A2A2A2A"
	$"2A2A2A2AFF23232323232323000000000000000005050505050505FF2A2A2A2A"
	$"2A2A2AFF232323232323232300000000000000000505050505050505FF2A2A2A"
	$"2A2AFF2323232323232323230000000000000000050505050505050505FF2A2A"
	$"2AFF23232323232323232323000000000000000005050505050505050505FF2A"
	$"2AFFD2D2D2D2D2D2D2D2D2D20000000000000000B9B9B9B9B9B9B9B9B9B9FF2A"
	$"2A2AFFD2D2D2D2D2D2D2D2D20000000000000000B9B9B9B9B9B9B9B9B9FF2A2A"
	$"2A2A2AFFD2D2D2D2D2D2D2D20000000000000000B9B9B9B9B9B9B9B9FF2A2A2A"
	$"2A2A2A2AFFD2D2D2D2D2D2D20000000000000000B9B9B9B9B9B9B9FF2A2A2A2A"
	$"2A2A2A2A2AFFD2D2D2D2D2D2D2D2D2D2B9B9B9B9B9B9B9B9B9B9FF2A2A2A2A2A"
	$"2A2A2A2A2A2AFFD2D2D2D2D2D2D2D2D2B9B9B9B9B9B9B9B9B9FF2A2A2A2A2A2A"
	$"2A2A2A2A2A2A2AFFD2D2D2D2D2D2D2D2B9B9B9B9B9B9B9B9FF2A2A2A2A2A2A2A"
	$"2A2A2A2A2A2A2A2AFFD2D2D2D2D2D2D2B9B9B9B9B9B9B9FF2A2A2A2A2A2A2A2A"
	$"2A2A2A2A2A2A2A2A2AFFD2D2D2D2D2D2B9B9B9B9B9B9FF2A2A2A2A2A2A2A2A2A"
	$"2A2A2A2A2A2A2A2A2A2AFFD2D2D2D2D2B9B9B9B9B9FF2A2A2A2A2A2A2A2A2A2A"
	$"2A2A2A2A2A2A2A2A2A2A2AFFD2D2D2D2B9B9B9B9FF2A2A2A2A2A2A2A2A2A2A2A"
	$"2A2A2A2A2A2A2A2A2A2A2A2AFFD2D2D2B9B9B9FF2A2A2A2A2A2A2A2A2A2A2A2A"
	$"2A2A2A2A2A2A2A2A2A2A2A2A2AFFD2D2B9B9FF2A2A2A2A2A2A2A2A2A2A2A2A2A"
	$"2A2A2A2A2A2A2A2A2A2A2A2A2A2AFFD2B9FF2A2A2A2A2A2A2A2A2A2A2A2A2A2A"
	$"2A2A2A2A2A2A2A2A2A2A2A2A2A2A2AFFFF2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A"
	$"2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A2A"
};
