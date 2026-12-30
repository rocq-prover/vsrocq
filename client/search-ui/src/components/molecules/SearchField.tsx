import {
    ChangeEvent,
    FunctionComponent,
    KeyboardEventHandler,
    useEffect,
    useRef,
    useState,
} from "react";
import { VscSearch } from "react-icons/vsc";
import { TextField } from "shared-ui";

import classes from "./SearchField.module.css";

type SearchFieldProps = {
    value: string;
    placeholder?: string;
    // focus the field each time it changes
    focus?: string;
    onTextInput: (e: ChangeEvent<HTMLInputElement>) => void;
    onKeyDown: KeyboardEventHandler<HTMLInputElement>;
};

const searchField: FunctionComponent<SearchFieldProps> = (props) => {
    const { value, onTextInput, onKeyDown, focus, placeholder } = props;
    const input = useRef<HTMLInputElement>(null);

    // The text field element is kept when the tab changes, so it is focused
    // explicitly rather than with its autofocus attribute
    useEffect(() => {
        if (!focus) {
            return;
        }
        const field = input.current;
        if (!field) {
            return;
        }
        // VS Code may give the focus to the panel after this runs, the
        // field is then focused again when the panel gets it
        const onFocus = () => field.focus();
        const timer = setTimeout(() => {
            field.focus();
            if (!document.hasFocus()) {
                window.addEventListener("focus", onFocus, { once: true });
            }
        }, 0);
        return () => {
            clearTimeout(timer);
            window.removeEventListener("focus", onFocus);
        };
    }, [focus]);
    const label = placeholder ?? "Search";

    const [focused, setFocused] = useState(false);
    const fieldPlaceholder = focused ? label + " (↑↓ for history)" : label;

    return (
        <TextField
            ref={input}
            className={classes.SearchField}
            placeholder={fieldPlaceholder}
            value={value}
            onChange={onTextInput}
            onKeyDown={onKeyDown}
            onFocus={() => setFocused(true)}
            onBlur={() => setFocused(false)}
            startIcon={<VscSearch />}
        />
    );
};

export default searchField;
