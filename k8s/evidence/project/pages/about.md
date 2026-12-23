---
title: About
description: Where these reports come from, what they can and cannot show, and how they are built.
sidebar_position: 99
---

# About these reports

These pages are [Evidence](https://github.com/evidence-dev/evidence) reports, written as Markdown and SQL and kept in git. Each page queries the CARE database live, every time it loads.

**What they can read.** The site connects as a database role that has no access to CARE's tables at all. It can only call a small set of `reporting.*` functions, and each one returns aggregate counts: patients by gender or age band, encounters by class and status, beds per facility, appointments by status. Names, phone numbers, addresses and identifiers never leave the database through this site.

**The data.** The CARE instance behind it, [care.rithviknishad.dev](https://care.rithviknishad.dev), is a development and demo deployment that tracks CARE's `develop` branch. The numbers are small and synthetic.

**Days.** CARE stores times in UTC. Daily and weekly charts bucket them by the day in India Standard Time.

**Ad-hoc questions.** For exploring the data beyond these fixed reports, there is a [Metabase](https://metabase.rithviknishad.dev) on the same database, behind a login.
