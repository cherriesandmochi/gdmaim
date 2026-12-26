# How to contribute?
GDMaim, improvements by the community.

## Reporting a issue
Use the issues tab to report any problems if something isn't working with your scripts.

>[!tip]
>Remember, the first step before making a **report issue** is to check if the problem does not come from something external to the plugin scope.

For a quick fix, please include these details.

* Image with errors and/or description of the issue with console message errors. (Required)
* Godot version. (Required)
* gdmaim last updated version. (Required, use the master branch to avoid confusion)

For the next details, we recommend that you first your check and identify where the problem raise in you project. It would help us resolve it if we could only see its origin without having to analyze you entire project.

* Part of the code or the entire file that you believe is causing the problem. (optional)
* Generated sourcemap. (optional)

## Add or fix a translation language
You can add or modify a language for the plugin by editing the file located at the following path: `res://addons/gdmaim/ui/l10n/translation.csv`

* If you add a new language, It must be the same language code used by the Godot editor, example: `en`, `zh_Hans`, `es`, `ru`, `pt`, `ja`

* If for any reason you need to customize the language filter, we do it in `res://addons/gdmaim/plugin.gd:_is_current_language`.

> *Thanks to the initiative of the PR [#204](https://github.com/cherriesandmochi/gdmaim/pull/204) by @IsMukiy*


## GDBC Library Troubleshooting
The library was normally updated for Godot 4.5, but if you have problems with future versions or the library for your operating system is not available, you will need to compile it yourself from the following link.

 [GDBC Repository Link](https://github.com/CodeNameTwister/gdbc)

If you encounter a problem compiling in a recent version of Godot, perhaps due to a change in the internal API, you can report the problem and we'll see if we can help you with that situation.

## Making a pull requests
You can always open a pull request and contribute some kind of change or improvement to the community; 

>[!note]
>Pull requests can take time for review and testing before being accepted.
>
>*`- as you know, having time for everything is something we would all like. ☕`*
