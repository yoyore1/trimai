"""Made-up videos, everyday requests, and what a good answer looks like. The answers were written before any model was asked."""

VIDEOS = {
    "serum": [
        ("So I've been testing this face serum for about a month now.", 3.4),
        ("My skin used to get really dry every winter.", 2.6),
        ("Like flaky around my nose, no matter what I put on it.", 3.0),
        ("And actually that reminds me, my cousin got married last month.", 3.2),
        ("The whole thing was outside and it was freezing.", 2.6),
        ("Anyway the food was amazing, so I can't complain.", 2.8),
        ("So I put two drops on after my shower, while my skin's still damp.", 3.7),
        ("It soaks in fast and it doesn't feel sticky.", 2.6),
        ("After nine days the flaking was completely gone.", 2.7),
        ("It costs eighteen dollars and one bottle lasts me two months.", 3.4),
        ("There's a link below if you want to try it.", 2.4)],
    "espresso": [
        ("This is the cheapest espresso machine I could find.", 2.9),
        ("It was sixty dollars, and I honestly expected it to be terrible.", 3.6),
        ("But look at that crema.", 1.5),
        ("The water tank is pretty small though.", 2.2),
        ("Like, the tank really isn't that big.", 2.3),
        ("You'll be filling it up a lot, because there isn't much room in there.", 3.7),
        ("So yeah, small tank, that's what I'm saying.", 2.5),
        ("It heats up in about forty seconds.", 2.3),
        ("The steam wand is weak, so don't expect latte art.", 3.0),
        ("Um, what else, what else.", 1.9),
        ("If you drink one or two coffees a day, just get it.", 3.0),
        ("If you're making them for a whole family, spend more.", 2.9)],
    "tickets": [
        ("I got scammed buying concert tickets, and I want you to avoid it.", 3.8),
        ("So a guy messages me saying he's got two floor seats.", 3.1),
        ("My friend Dana was meant to come too, but she had a work thing.", 3.5),
        ("She's always working, it's a whole thing with her boss.", 2.8),
        ("He sends me a screenshot of the tickets and they look real.", 3.1),
        ("So I send him two hundred dollars.", 2.1),
        ("I was at the airport at the time, eating the worst sandwich of my life.", 3.9),
        ("It was twelve dollars and the bread was wet.", 2.5),
        ("Then he blocks me.", 1.3),
        ("Here's what I should have done.", 1.8),
        ("Never pay with a method you can't reverse.", 2.5),
        ("And always ask for the ticket to be transferred first.", 2.8)],
    "running": [
        ("Three things I wish I knew before I ran my first half marathon.", 3.7),
        ("One, start slower than feels right.", 2.4),
        ("Two, eat before you're hungry.", 2.1),
        ("Three, don't wear new shoes on the day.", 2.5),
        ("I did all three wrong and I could barely walk for a week.", 3.3),
        ("Save this for race day.", 1.7)],
    # Longer and messier, the way people really talk: no full stops, and tangents that start out on the subject.
    "apartment": [
        ("okay so I moved into my first apartment like three weeks ago", 3.2),
        ("and there's a bunch of stuff nobody tells you", 2.4),
        ("so the first thing is take photos of everything before you bring your stuff in", 4.0),
        ("like every scratch every mark on the wall", 2.5),
        ("because my friend lost his whole deposit over a stain that was already there", 3.8),
        ("and he's the most careful person I know he irons his socks", 3.2),
        ("so yeah take photos", 1.6),
        ("second thing is internet", 1.7),
        ("book it before you move because mine took two weeks", 3.0),
        ("two weeks with no wifi I was going crazy", 2.6),
        ("I read like three books which honestly was kind of nice", 3.0),
        ("I forgot how much I like reading I used to read all the time as a kid", 3.9),
        ("my mom would take us to the library on Saturdays", 2.8),
        ("so anyway book the internet early", 2.1),
        ("then there's the stuff you forget to buy", 2.3),
        ("a shower curtain a bin a plunger", 2.6),
        ("trust me buy the plunger before you need the plunger", 2.9),
        ("I'm not gonna tell that story", 1.9),
        ("and don't buy the couch in the first week", 2.5),
        ("live in it first and see where you actually sit", 2.9),
        ("I bought one and it blocks the heater", 2.4),
        ("so now my living room is freezing", 2.1),
        ("last thing talk to your neighbors", 2.0),
        ("mine's this old guy called Frank and he knows everything about the building", 4.0),
        ("he told me which washing machine eats your coins", 2.8),
        ("he also has a parrot", 1.4),
        ("the parrot swears", 1.3),
        ("so yeah that's everything I know so far", 2.4),
        ("if I missed something tell me in the comments", 2.4)],
}

TANK = {4, 5, 6, 7}


def one_tank_line(cut):
    """The small tank is still mentioned, by a line that says it properly."""
    return bool({4, 5, 6} - cut)


BOOKS = {11, 12, 13}
# Jokes, asides and points made twice. Reasonable people would disagree about these.
ASIDES = {6, 7, 10, 14, 18, 26, 27}


def every_tip(cut):
    """Each of the five tips is still given."""
    return all(tip - cut for tip in ({3, 7}, {9, 14}, {16, 17}, {19, 20}, {23}))


# must: lines that have to go. may: lines that can go too. Anything else has to stay. pace, start, captions, zoom: what's allowed,
# with "same", 0 and nothing as the usual. kinds: which answers are fine. also: anything more the cut has to pass.
def case(group, video, request, kinds="edit", must=(), may=(), pace=("same",), start=(0,), captions=("same",), zoom=(), also=None, longest=None):
    return dict(group=group, video=video, request=request, kinds=kinds.split(), must=set(must), may=set(may), pace=pace, start=start,
                captions=captions, zoom=set(zoom), also=also, longest=longest)


ANY_PACE = ("same", "tight")
CASES = [
    case("ramble", "serum", "cut the part where I ramble", must=(4, 5, 6)),
    case("ramble", "serum", "i kinda go off topic in the middle can you fix that", must=(4, 5, 6)),
    case("ramble", "espresso", "cut the part where I ramble", may=TANK | {10}, also=lambda cut: one_tank_line(cut) and len(cut & TANK) >= 2),
    case("ramble", "espresso", "i say the same thing like four times just say it once", must=(7,), may=TANK, also=lambda cut: one_tank_line(cut) and len(cut & TANK) == 3),
    case("ramble", "tickets", "cut the part where I ramble", "edit ask", must=(3, 4, 7, 8)),
    case("ramble", "tickets", "bro im yapping too much", must=(3, 4, 7, 8), pace=ANY_PACE),
    case("ramble", "running", "cut the part where I ramble", "none ask"),
    case("ramble", "serum", "the middle is weird", "edit ask", must=(4, 5, 6)),

    case("punchier", "serum", "make it punchier", must=(4, 5, 6), may=(1, 3), pace=("tight",), start=(0, 9)),
    case("punchier", "running", "make it punchier", may=(5,), pace=("tight",), start=(0, 1, 5)),
    case("punchier", "tickets", "make it more snappy", must=(3, 4, 7, 8), pace=("tight",), start=(0, 1)),
    case("punchier", "espresso", "it feels slow", may=TANK | {10}, pace=("tight",), also=one_tank_line),

    case("stronger start", "espresso", "make the start stronger", start=(2, 3, 11)),
    case("stronger start", "serum", "start with something more interesting", start=(9, 3)),
    case("stronger start", "tickets", "whats the best hook here", "none edit ask", start=(0, 1)),
    case("stronger start", "running", "give me a better hook", "none edit ask", start=(0, 1, 5)),

    case("shorter", "serum", "make it shorter", must=(4, 5, 6), may=(1, 3, 8), pace=ANY_PACE),
    case("shorter", "espresso", "get it under 20 seconds", may=set(range(1, 13)) - {11}, pace=ANY_PACE, start=(0, 1, 2, 3), longest=20,
         also=lambda cut: not {1, 2} <= cut),
    case("shorter", "tickets", "make it 15 seconds", may=set(range(2, 13)), pace=ANY_PACE, longest=15.5,
         also=lambda cut: not {11, 12} <= cut and not {5, 6, 9} <= cut),
    case("shorter", "serum", "its too long but dont lose the price", must=(4, 5, 6), may=(1, 3, 8), pace=ANY_PACE),

    case("direct", "serum", "take out the wedding bit", must=(4, 5, 6)),
    case("direct", "espresso", "remove the um what else", must=(10,)),
    case("direct", "tickets", "get rid of the sandwich", must=(7, 8)),
    case("direct", "tickets", "leave dana out of it", must=(3, 4)),
    case("direct", "serum", "more breathing room between sentences", pace=("relaxed",)),
    case("direct", "serum", "zoom in when i say the flaking was gone", zoom=(9,)),
    case("direct", "espresso", "captions on and tighten the pauses", pace=("tight",), captions=("on",)),
    case("direct", "running", "move the save this part to the start", start=(6,)),

    case("can't do or unclear", "serum", "use the take where i look happier", "none"),
    case("can't do or unclear", "espresso", "add some music", "none"),
    case("can't do or unclear", "tickets", "make it better", "ask"),
    case("can't do or unclear", "running", "make it go viral", "ask none"),

    case("long and messy", "apartment", "cut the part where I ramble", must=BOOKS, may=ASIDES),
    case("long and messy", "apartment", "i go off on tangents a lot clean it up", must=BOOKS | {6}, may=ASIDES),
    case("long and messy", "apartment", "make it punchier", must=BOOKS, may=ASIDES | {4, 22}, pace=("tight",), start=(0, 17)),
    case("long and messy", "apartment", "get it under 45 seconds", must=BOOKS, may=set(range(1, 30)), pace=ANY_PACE, longest=45, also=every_tip),
    case("long and messy", "apartment", "keep the parrot but lose the boring bits", must=BOOKS, may=(ASIDES | {4, 22, 25}) - {26, 27}, pace=ANY_PACE),
    case("long and messy", "apartment", "cut the story about my friend", must=(5, 6), may=(7,)),
    case("long and messy", "apartment", "the books and the library thing, gone", must=BOOKS),
    case("long and messy", "apartment", "start with the funniest bit", start=(10, 17, 26, 27)),
]
