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
