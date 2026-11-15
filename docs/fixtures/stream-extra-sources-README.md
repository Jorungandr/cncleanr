# Price and platform counter fixtures

## Open Prices

stream-price-cases.csv contains twenty public price facts downloaded on
2026-11-15. Price IDs and currency labels remain attached to each numerical
value. Expected values use independent Decimal conversion. The workflow
preserves each currency label and parses the published price amount.

Attribution is Open Food Facts contributors, Open Prices. This data fixture
is supplied under ODbL 1.0, following the project's data licence statement.
[Data and licence statement](https://github.com/openfoodfacts/open-prices/blob/main/docs/guides/data.md).
[ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/).
[API query](https://prices.openfoodfacts.org/api/v1/prices?size=20).

## GitHub counters

stream-counter-cases.csv contains twelve public numerical metadata facts from
four repositories, read through the public GitHub repository API on 2026-11-15.
Repository identifiers remain attached. These counters are a dated snapshot.

* [tidyverse/readr](https://api.github.com/repos/tidyverse/readr)
* [Rdatatable/data.table](https://api.github.com/repos/Rdatatable/data.table)
* [tidyverse/dplyr](https://api.github.com/repos/tidyverse/dplyr)
* [Jorungandr/cncleanr](https://api.github.com/repos/Jorungandr/cncleanr)

Fields are stars, forks and open_issues, selected from the corresponding API
metadata. The price fixture's ODbL attribution applies to that price fixture.
The government-data attribution is recorded separately with its own fixture.

Downloads and SHA256 records for these queries are retained under ignored
outputs/stream-phase-2026-11-15/extra-sources.json.
