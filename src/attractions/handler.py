def handler(event, context):
    return {
        "attractions": [
            {
                "name": "Space Needle",
                "city": "Seattle",
                "category": "landmark"
            },
            {
                "name": "Pike Place Market",
                "city": "Seattle",
                "category": "market"
            },
            {
                "name": "Museum of Pop Culture",
                "city": "Seattle",
                "category": "museum"
            }
        ],
        "count": 3
    }
