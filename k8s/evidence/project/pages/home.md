---
title: CARE at a glance
description: Headline numbers for the CARE instance at care.rithviknishad.dev — patients, encounters, beds and appointments, live.
sidebar_position: 1
---

# CARE at a glance

Live, aggregate numbers from the [CARE](https://care.rithviknishad.dev) instance running on avocado. It holds **demo data**. Every figure is a count; no page here shows an individual patient or staff member.

```sql summary
select * from reporting.summary()
```

{% row %}
{% big_value data="summary" value="sum(patients)" title="Patients" fmt="num0" /%}
{% big_value data="summary" value="sum(encounters_in_progress)" title="Encounters in progress" fmt="num0" /%}
{% big_value data="summary" value="sum(beds_occupied)" title="Beds occupied" fmt="num0" /%}
{% big_value data="summary" value="sum(appointments)" title="Appointments booked" fmt="num0" /%}
{% big_value data="summary" value="sum(facilities)" title="Facilities" fmt="num0" /%}
{% /row %}

```sql gender
select * from reporting.patients_by_gender()
```

```sql age_bands
select * from reporting.patients_by_age_band()
```

{% row %}
{% pie_chart data="gender" category="gender" value="sum(patients)" title="Living patients by gender" pct=true legend=true /%}
{% bar_chart data="age_bands" x="age_band" y="sum(patients)" series="gender" x_sort=["0-14", "15-29", "30-44", "45-59", "60-74", "75+", "unknown"] title="Living patients by age band" y_fmt="num0" /%}
{% /row %}

```sql beds
select * from reporting.bed_occupancy()
```

```sql encounters
select * from reporting.encounters_by_facility()
```

{% row %}
{% bar_chart data="encounters" x="encounter_class" y="sum(encounters)" series="status" title="Encounters by class and status" y_fmt="num0" /%}
{% table data="beds" title="Bed occupancy by facility" /%}
{% /row %}

See [Patients](/patients) and [Care delivery](/care-delivery) for trends, and [About](/about) for where these numbers come from.
