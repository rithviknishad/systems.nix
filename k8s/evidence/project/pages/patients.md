---
title: Patients
description: Patient registrations over time and the demographics of living patients, aggregated.
sidebar_position: 2
---

# Patients

```sql registrations
select * from reporting.registrations_by_day(current_date - 364, current_date)
```

{% big_value data="registrations" value="sum(registrations)" title="Registrations, last 365 days" fmt="num0" /%}

{% bar_chart data="registrations" x="day" y="sum(registrations)" date_grain="week" title="New registrations per week (IST)" y_fmt="num0" /%}

```sql gender
select * from reporting.patients_by_gender()
```

```sql age_bands
select * from reporting.patients_by_age_band()
```

{% row %}
{% table data="gender" title="Living patients by gender, as recorded" /%}
{% bar_chart data="age_bands" x="age_band" y="sum(patients)" series="gender" x_sort=["0-14", "15-29", "30-44", "45-59", "60-74", "75+", "unknown"] title="Age bands" y_fmt="num0" /%}
{% /row %}

Gender values are shown as CARE records them (`male`, `female`, `transgender`, `non_binary`, …). Age comes from the date of birth, or the year of birth when that is all CARE has.
