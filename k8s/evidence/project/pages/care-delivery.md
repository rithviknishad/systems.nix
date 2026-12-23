---
title: Care delivery
description: Encounters, bed occupancy, appointments and service requests across facilities, aggregated.
sidebar_position: 3
---

# Care delivery

## Encounters

```sql encounters_daily
select * from reporting.encounters_by_day(current_date - 364, current_date)
```

{% bar_chart data="encounters_daily" x="day" y="sum(encounters)" series="encounter_class" date_grain="week" title="Encounters started per week, by class (IST)" y_fmt="num0" /%}

```sql encounters
select * from reporting.encounters_by_facility()
```

{% table data="encounters" title="Encounters per facility, class and status" /%}

## Beds

```sql beds
select * from reporting.bed_occupancy()
```

{% row %}
{% bar_chart data="beds" x="facility" y="sum(occupied)" title="Occupied beds per facility" y_fmt="num0" /%}
{% table data="beds" title="Beds, occupied and occupancy %" /%}
{% /row %}

## Appointments

```sql appointments_daily
select * from reporting.appointments_by_day(current_date - 364, current_date + 30)
```

```sql appointments
select * from reporting.appointments_by_facility()
```

{% row %}
{% bar_chart data="appointments_daily" x="day" y="sum(appointments)" series="status" date_grain="week" title="Appointments per week of the slot, by status" y_fmt="num0" /%}
{% table data="appointments" title="Appointments per facility and resource type" /%}
{% /row %}

## Service requests

```sql service_requests
select * from reporting.service_requests_by_category()
```

{% bar_chart data="service_requests" x="category" y="sum(service_requests)" series="status" title="Service requests by category and status" y_fmt="num0" /%}
