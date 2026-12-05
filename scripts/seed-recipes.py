#!/usr/bin/env python3
"""Fills the local dev server (scripts/dev-server.sh) with a few recipes, groceries and a week plan.

Signs in as the dev-server test account and calls the same tRPC procedures the app does.
Usage: scripts/seed-recipes.py [server]   (default http://localhost:3000)
"""
import json, re, sys, urllib.parse, urllib.request
from datetime import date, timedelta

SERVER = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:3000"
SCRIPT = open(__file__.replace("seed-recipes.py", "dev-server.sh")).read()
EMAIL = re.search(r'TEST_EMAIL="(.+)"', SCRIPT).group(1)
PASSWORD = re.search(r'TEST_PASSWORD="(.+)"', SCRIPT).group(1)


def request(path, body=None, cookie=None, method=None):
    req = urllib.request.Request(SERVER + path, method=method or ("POST" if body is not None else "GET"))
    req.add_header("Content-Type", "application/json")
    req.add_header("expo-origin", "norish://")
    if cookie:
        req.add_header("Cookie", cookie)
    data = json.dumps(body).encode() if body is not None else None
    with urllib.request.urlopen(req, data) as res:
        return res.headers.get_all("Set-Cookie") or [], json.loads(res.read() or b"null")


def trpc(path, payload, cookie, mutation=True, meta=None):
    envelope = {"json": payload, **({"meta": meta} if meta else {})}
    if mutation:
        _, out = request(f"/api/trpc/{path}", envelope, cookie)
    else:
        _, out = request(f"/api/trpc/{path}?input=" + urllib.parse.quote(json.dumps(envelope)), None, cookie)
    return out["result"]["data"]["json"]


cookies, _ = request("/api/auth/sign-in/email", {"email": EMAIL, "password": PASSWORD})
cookie = "; ".join(c.split(";")[0] for c in cookies)


def ingredients(lines):
    out = []
    for order, line in enumerate(lines):
        amount, unit, name = None, None, line
        m = re.match(r"^([\d.]+)\s*(g|kg|ml|l|tbsp|tsp|cup|cups|clove|cloves)?\s+(.*)$", line)
        if m and not line.startswith("#"):
            amount, unit, name = float(m.group(1)), m.group(2), m.group(3)
        out.append({"ingredientName": name, "amount": amount, "unit": unit, "order": order,
                    "ingredientId": None, "systemUsed": "metric"})
    return out


def steps(lines):
    return [{"step": s, "order": i, "systemUsed": "metric"} for i, s in enumerate(lines)]


RECIPES = [
    dict(name="Shakshuka with Feta", servings=2, prepMinutes=10, cookMinutes=25, totalMinutes=35,
         description="Eggs poached in a smoky, spiced tomato and pepper sauce.",
         tags=[{"name": "breakfast"}, {"name": "vegetarian"}],
         recipeIngredients=ingredients(["2 tbsp olive oil", "1 onion", "1 red pepper", "3 cloves garlic",
                                        "1 tsp smoked paprika", "1 tsp cumin", "800 g chopped tomatoes",
                                        "4 eggs", "60 g feta", "fresh parsley"]),
         steps=steps(["Soften the onion and pepper in the oil for 8 minutes.",
                      "Add garlic, paprika and cumin; cook 1 minute until fragrant.",
                      "Pour in the tomatoes and simmer for 10 minutes until thick.",
                      "Make four wells, crack in the eggs, cover and cook 6 minutes.",
                      "Crumble over the feta, scatter parsley and serve with bread."])),
    dict(name="Lemon Ricotta Pancakes", servings=4, prepMinutes=10, cookMinutes=15, totalMinutes=25,
         description="Fluffy, tender pancakes with bright lemon and a blueberry compote.",
         tags=[{"name": "breakfast"}, {"name": "sweet"}],
         recipeIngredients=ingredients(["# Pancakes", "250 g ricotta", "2 eggs", "180 ml milk", "1 lemon",
                                        "150 g flour", "2 tsp baking powder", "2 tbsp sugar",
                                        "# Compote", "200 g blueberries", "1 tbsp honey"]),
         steps=steps(["# Compote", "Simmer blueberries and honey for 5 minutes, then set aside.",
                      "# Pancakes", "Whisk ricotta, eggs, milk and the lemon's zest and juice.",
                      "Fold in flour, baking powder and sugar until just combined.",
                      "Cook ladlefuls in a buttered pan, 2 minutes a side.",
                      "Stack and spoon over the warm compote."])),
    dict(name="Thai Green Curry", servings=4, prepMinutes=15, cookMinutes=20, totalMinutes=35,
         description="A fragrant weeknight curry with chicken, coconut and Thai basil.",
         tags=[{"name": "dinner"}, {"name": "spicy"}],
         recipeIngredients=ingredients(["1 tbsp oil", "3 tbsp green curry paste", "400 ml coconut milk",
                                        "500 g chicken thighs", "1 aubergine", "150 g green beans",
                                        "1 tbsp fish sauce", "1 tsp sugar", "Thai basil", "jasmine rice"]),
         steps=steps(["Fry the curry paste in the oil for 2 minutes.",
                      "Add half the coconut milk and cook until the oil splits.",
                      "Add the chicken and aubergine; simmer 10 minutes.",
                      "Pour in the rest of the coconut milk and the beans; cook 5 minutes.",
                      "Season with fish sauce and sugar, finish with basil, serve with rice."])),
    dict(name="Roasted Tomato Soup", servings=4, prepMinutes=10, cookMinutes=45, totalMinutes=55,
         description="Slow-roasted tomatoes blended into a velvety soup.",
         tags=[{"name": "soup"}, {"name": "vegetarian"}],
         recipeIngredients=ingredients(["1 kg tomatoes", "1 onion", "1 head garlic", "3 tbsp olive oil",
                                        "750 ml vegetable stock", "fresh basil", "100 ml cream"]),
         steps=steps(["Roast tomatoes, onion and garlic with oil at 200°C for 40 minutes.",
                      "Squeeze out the garlic and blend everything with the stock.",
                      "Warm through, stir in the cream and top with basil."])),
    dict(name="Miso Glazed Salmon", servings=2, prepMinutes=5, cookMinutes=12, totalMinutes=17,
         description="Sweet-savoury salmon under the grill, with sesame greens.",
         tags=[{"name": "dinner"}, {"name": "quick"}],
         recipeIngredients=ingredients(["2 salmon fillets", "2 tbsp white miso", "1 tbsp mirin",
                                        "1 tsp honey", "200 g pak choi", "1 tsp sesame oil", "sesame seeds"]),
         steps=steps(["Mix miso, mirin and honey; brush over the salmon.",
                      "Grill for 8–10 minutes until caramelised.",
                      "Stir-fry the pak choi in sesame oil for 2 minutes.",
                      "Serve the salmon on the greens with sesame seeds."])),
]

existing = {r["name"] for r in trpc("recipes.list", {}, cookie, mutation=False)["recipes"]}
ids = []
for recipe in RECIPES:
    if recipe["name"] in existing:
        continue
    ids.append(trpc("recipes.create", {"systemUsed": "metric", **recipe}, cookie))
    print("recipe:", recipe["name"])
print(f"{len(ids)} recipes created")

# A plan for the next few days and a few groceries, only into an empty plan and list.
all_recipes = trpc("recipes.list", {}, cookie, mutation=False)["recipes"]
by_name = {r["name"]: r["id"] for r in all_recipes}
today = date.today()
if not trpc("calendar.listItems", {"startISO": today.isoformat(),
                                    "endISO": (today + timedelta(days=13)).isoformat()}, cookie, mutation=False):
    plan = [(0, "Breakfast", "Shakshuka with Feta"), (0, "Dinner", "Thai Green Curry"),
            (1, "Dinner", "Miso Glazed Salmon"), (2, "Lunch", "Roasted Tomato Soup"),
            (3, "Breakfast", "Lemon Ricotta Pancakes")]
    for offset, slot, name in plan:
        trpc("calendar.createItem", {"date": (today + timedelta(days=offset)).isoformat(), "slot": slot,
                                     "itemType": "recipe", "recipeId": by_name[name]}, cookie)
    trpc("calendar.createItem", {"date": (today + timedelta(days=2)).isoformat(), "slot": "Dinner",
                                 "itemType": "note", "title": "Pizza night out"}, cookie)
    print("plan: 6 items")
if not trpc("groceries.list", {}, cookie, mutation=False)["groceries"]:
    trpc("groceries.create", [{"name": n, "amount": a, "unit": u} for n, a, u in [
        ("sourdough bread", 1, None), ("oat milk", 2, "liter"), ("bananas", 6, None),
        ("coffee beans", 500, "gram"), ("limes", 3, None)]], cookie)
    print("groceries: 5 items")
