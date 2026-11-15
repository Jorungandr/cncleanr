# Streaming workflow source cases

The 160 numeric fields in stream-source-cases.csv select the first and last
eight source records from each of two downloads made on 2026-11-15. They are
part of the 3430 newly downloaded numeric fields checked locally.

Agriculture uses the Ministry of Agriculture resource linked from dataset
93697. The downloaded resource contains 335 agricultural trade records with
num_weight and pic fields. Both numeric fields retain their published scale.
Source identifiers, row positions and field names are preserved in the fixture.
[Dataset and attribution](https://data.gov.tw/dataset/93697).
[Resource](https://data.moa.gov.tw/Service/OpenData/TransService.aspx?IsTransData=1&UnitId=5QqP1CW9W7cA).

Transport uses Taipei City's monthly MRT passenger statistics, dataset 132092.
The download contains 345 records and eight numeric fields. Fields labelled
[千元] use a declared thousand-yuan header multiplier. Other fields retain
their published numerical scale.
[Dataset and attribution](https://data.gov.tw/dataset/132092).
[Resource](https://tsis.dbas.gov.taipei/statis/webMain.aspx?compmode=0&cycle=1&deflst=2&funid=a04002401&kind=21&nzo=1&outkind=3&outmode=12&sys=220&type=0&ymf=8701).

Both catalogue entries use the Open Government Data License version 1.
[License](https://data.gov.tw/license).
Providers are the Ministry of Agriculture and Taipei City Department of Budget,
Accounting and Statistics. Retain this attribution when reusing these excerpts.

Independent expected values were built with Python Decimal from the downloaded
numeric fields and explicit thousand-yuan metadata. Raw text is preserved.

SHA256 checksums of retained downloads follow.

* agriculture.json `bcba8c50f76e36b78d4ac30a40e4df797e71f87ca0759c20341d777ad65752b2`
* transport.csv `4f5b40d64f44c57d908110a64a5adbed0bf978600a326f707883a02449289ea3`
* Full generated source-cases.csv `e90eba7a80eee51923fa8df4b5414c02e0e2dc817c75a55600190f66fcd06e73`

Raw downloads, build scripts and the full numeric table are retained under
ignored outputs/stream-phase-2026-11-15/.
